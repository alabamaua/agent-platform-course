package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
)

// Platform health: three checks of what is installed (Applications, pods, Agents), then one short turn
// ("ping") for every Agent, all at the same time. An Agent that has not answered when the SLA ends has
// failed. The dashboard (health_model.go) and the plain output (health_plain.go) both read the events
// that runHealth sends; neither holds logic of its own.

const agentNamespace = "kagent"

// The three checks, in the order they are shown.
const (
	checkApps = iota
	checkPods
	checkAgents
	checkCount
)

var checkNames = [checkCount]string{"Applications", "Pods", "Agents"}

type healthOptions struct {
	cluster    string
	kagentBin  string // KAGENT_BIN; empty: the first kagent of the pinned version on PATH or in ~/.local/bin
	cliVersion string // the pinned kagent CLI version (platform-lock.json); empty: any version
	ping       bool
	only       []string      // ping only these Agents; empty: every Agent
	sla        time.Duration // one Agent's whole turn: new Session, message, answer
	parallel   int           // pings at the same time; 0: all
}

func (o healthOptions) kubeContext() string { return "kind-" + o.cluster }

// agentInfo is one Agent as `kubectl get agents` reports it.
type agentInfo struct {
	Name     string
	Harness  string
	Ready    bool
	NotReady string // why, when Ready is false
}

// Events, in the order a run sends them: one checkEvent per check, one pingListEvent, then for every
// Agent a pingStartEvent and a pingDoneEvent, and healthDoneEvent last.
type checkEvent struct {
	check   int
	ok      bool
	summary string
	details []string // one line per thing that is wrong
}

type pingListEvent struct {
	agents []agentInfo
	note   string // why nothing is pinged, when agents is empty
}

type pingStartEvent struct{ name string }

type pingDoneEvent struct {
	name   string
	ok     bool
	detail string
	took   time.Duration
}

type healthDoneEvent struct{}

// ---------------------------------------------------------------- parsing (pure, tested)

// appProblems lists every Application that is not Synced and Healthy.
func appProblems(raw []byte) (total int, bad []string, err error) {
	apps, err := parseApps(raw)
	if err != nil {
		return 0, nil, err
	}
	for _, a := range apps {
		if !a.ready() {
			bad = append(bad, fmt.Sprintf("%s: %s/%s", a.Name, a.Sync, a.Health))
		}
	}
	return len(apps), bad, nil
}

// podProblems lists every pod that is neither Succeeded nor Running with all containers ready.
func podProblems(raw []byte) (total int, bad []string, err error) {
	var list struct {
		Items []struct {
			Metadata struct{ Namespace, Name string } `json:"metadata"`
			Status   struct {
				Phase             string `json:"phase"`
				ContainerStatuses []struct {
					Name         string `json:"name"`
					Ready        bool   `json:"ready"`
					RestartCount int    `json:"restartCount"`
					State        struct {
						Waiting    *struct{ Reason string } `json:"waiting"`
						Terminated *struct{ Reason string } `json:"terminated"`
					} `json:"state"`
				} `json:"containerStatuses"`
			} `json:"status"`
		} `json:"items"`
	}
	if err := json.Unmarshal(raw, &list); err != nil {
		return 0, nil, err
	}
	for _, p := range list.Items {
		if p.Status.Phase == "Succeeded" {
			continue
		}
		var why []string
		for _, c := range p.Status.ContainerStatuses {
			if c.Ready {
				continue
			}
			reason := "not ready"
			if c.State.Waiting != nil && c.State.Waiting.Reason != "" {
				reason = c.State.Waiting.Reason
			} else if c.State.Terminated != nil && c.State.Terminated.Reason != "" {
				reason = c.State.Terminated.Reason
			}
			why = append(why, fmt.Sprintf("%s %s, %d restarts", c.Name, reason, c.RestartCount))
		}
		if p.Status.Phase == "Running" && len(why) == 0 {
			continue
		}
		line := fmt.Sprintf("%s/%s: %s", p.Metadata.Namespace, p.Metadata.Name, p.Status.Phase)
		if len(why) > 0 {
			line += " (" + strings.Join(why, "; ") + ")"
		}
		bad = append(bad, line)
	}
	return len(list.Items), bad, nil
}

// parseAgents reads `kubectl get agents -o json`, sorted by name.
func parseAgents(raw []byte) ([]agentInfo, error) {
	var list struct {
		Items []struct {
			Metadata struct{ Name string } `json:"metadata"`
			Spec     struct {
				HarnessRef struct{ Name string } `json:"harnessRef"`
			} `json:"spec"`
			Status struct {
				Conditions []struct{ Type, Status, Message string } `json:"conditions"`
			} `json:"status"`
		} `json:"items"`
	}
	if err := json.Unmarshal(raw, &list); err != nil {
		return nil, err
	}
	agents := make([]agentInfo, 0, len(list.Items))
	for _, it := range list.Items {
		a := agentInfo{Name: it.Metadata.Name, Harness: it.Spec.HarnessRef.Name, NotReady: "no Ready condition"}
		for _, c := range it.Status.Conditions {
			if c.Type != "Ready" {
				continue
			}
			a.Ready = c.Status == "True"
			a.NotReady = c.Message
			if a.NotReady == "" {
				a.NotReady = "Ready is " + c.Status
			}
		}
		agents = append(agents, a)
	}
	sort.Slice(agents, func(i, j int) bool { return agents[i].Name < agents[j].Name })
	return agents, nil
}

// pingPrompt is what an Agent is asked and what its answer must hold. A workflow agent (Harness
// "workflow") runs its own graph and cannot be told to repeat a word, so any answer counts.
func pingPrompt(a agentInfo) (prompt, expect string) {
	if a.Harness == "workflow" {
		return "Is Kubernetes a container orchestrator? Answer in one short sentence.", ""
	}
	word := "PONG-" + strings.ToUpper(strings.ReplaceAll(a.Name, "-", "_"))
	return "Reply with exactly this and nothing else: " + word, word
}

var spaces = regexp.MustCompile(`\s+`)

// judgeReply decides one ping from what the CLI printed and how it ended.
func judgeReply(out string, runErr error, expect string) (ok bool, detail string) {
	flat := strings.TrimSpace(spaces.ReplaceAllString(out, " "))
	switch {
	case strings.Contains(out, "TASK_STATE_FAILED"):
		return false, "the turn failed: " + tail(flat, 160)
	case runErr != nil:
		return false, "the turn ended with an error: " + tail(flat+" "+runErr.Error(), 160)
	case expect == "" && flat == "":
		return false, "an empty answer"
	case expect == "":
		return true, "answered"
	case strings.Contains(strings.ToUpper(flat), expect):
		return true, "answered " + expect
	}
	return false, "the answer does not hold " + expect + ": " + tail(flat, 120)
}

func tail(s string, n int) string {
	s = strings.TrimSpace(s)
	if r := []rune(s); len(r) > n {
		return "…" + string(r[len(r)-n:])
	}
	return s
}

// selectAgents picks the Agents to ping: every Agent, or the ones named in only (unknown names are
// returned so they can be reported as failed).
func selectAgents(all []agentInfo, only []string) (chosen []agentInfo, unknown []string) {
	if len(only) == 0 {
		return all, nil
	}
	byName := map[string]agentInfo{}
	for _, a := range all {
		byName[a.Name] = a
	}
	for _, n := range only {
		if a, ok := byName[n]; ok {
			chosen = append(chosen, a)
		} else {
			unknown = append(unknown, n)
		}
	}
	return chosen, unknown
}

// ---------------------------------------------------------------- running

// kubectlJSON runs one `kubectl get ... -o json` with its own timeout.
func kubectlJSON(parent context.Context, kubeContext string, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(parent, 20*time.Second)
	defer cancel()
	full := append([]string{"--context", kubeContext, "get"}, args...)
	out, err := exec.CommandContext(ctx, "kubectl", append(full, "-o", "json")...).Output()
	if err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) && len(ee.Stderr) > 0 {
			return nil, errString(strings.TrimSpace(strings.SplitN(string(ee.Stderr), "\n", 2)[0]))
		}
		return nil, err
	}
	return out, nil
}

// countCheck turns a total and a list of problems into a checkEvent.
func countCheck(check int, total int, bad []string, err error, good, none string) checkEvent {
	switch {
	case err != nil:
		return checkEvent{check: check, summary: "cannot read: " + err.Error()}
	case total == 0:
		return checkEvent{check: check, summary: none}
	case len(bad) > 0:
		return checkEvent{check: check, summary: fmt.Sprintf("%d of %d are not %s", len(bad), total, good), details: bad}
	}
	return checkEvent{check: check, ok: true, summary: fmt.Sprintf("%d of %d %s", total, total, good)}
}

// runHealth does the whole run and closes nothing: it sends healthDoneEvent last. Cancel ctx to stop it.
func runHealth(ctx context.Context, o healthOptions, events chan<- any) {
	defer func() { events <- healthDoneEvent{} }()
	kc := o.kubeContext()
	var agents []agentInfo
	var agentsErr error
	var wg sync.WaitGroup
	wg.Add(3)
	go func() {
		defer wg.Done()
		raw, err := kubectlJSON(ctx, kc, "applications.argoproj.io", "-n", "argocd")
		var total int
		var bad []string
		if err == nil {
			total, bad, err = appProblems(raw)
		}
		events <- countCheck(checkApps, total, bad, err, "Synced and Healthy", "no ArgoCD Applications found")
	}()
	go func() {
		defer wg.Done()
		raw, err := kubectlJSON(ctx, kc, "pods", "-A")
		var total int
		var bad []string
		if err == nil {
			total, bad, err = podProblems(raw)
		}
		events <- countCheck(checkPods, total, bad, err, "ready", "no pods found")
	}()
	go func() {
		defer wg.Done()
		raw, err := kubectlJSON(ctx, kc, "agents.api.kagent.dev", "-n", agentNamespace)
		if err == nil {
			agents, err = parseAgents(raw)
		}
		agentsErr = err
		var bad []string
		for _, a := range agents {
			if !a.Ready {
				bad = append(bad, a.Name+": "+a.NotReady)
			}
		}
		events <- countCheck(checkAgents, len(agents), bad, err, "Ready", "no Agents in "+agentNamespace)
	}()
	wg.Wait()

	if !o.ping {
		events <- pingListEvent{note: "skipped (PING=0)"}
		return
	}
	if agentsErr != nil || len(agents) == 0 {
		events <- pingListEvent{note: "no Agents to ping"}
		return
	}
	chosen, unknown := selectAgents(agents, o.only)
	list := append([]agentInfo{}, chosen...)
	for _, n := range unknown {
		list = append(list, agentInfo{Name: n, NotReady: "no such Agent in " + agentNamespace})
	}
	events <- pingListEvent{agents: list}
	failAll := func(why string) {
		for _, a := range list {
			events <- pingDoneEvent{name: a.Name, detail: why}
		}
	}
	bin, err := findKagent(ctx, o.kagentBin, o.cliVersion)
	if err != nil {
		failAll(err.Error())
		return
	}
	o.kagentBin = bin
	pfCtx, stopForward := context.WithCancel(ctx)
	defer stopForward()
	url, err := portForward(pfCtx, kc)
	if err != nil {
		failAll("no port-forward to kagent-controller: " + err.Error())
		return
	}

	slots := o.parallel
	if slots <= 0 || slots > len(list) {
		slots = len(list)
	}
	gate := make(chan struct{}, slots)
	var pings sync.WaitGroup
	for _, a := range list {
		if !a.Ready {
			events <- pingDoneEvent{name: a.Name, detail: "not pinged: " + a.NotReady}
			continue
		}
		pings.Add(1)
		go func(a agentInfo) {
			defer pings.Done()
			select {
			case gate <- struct{}{}:
			case <-ctx.Done():
				return
			}
			defer func() { <-gate }()
			events <- pingStartEvent{name: a.Name}
			start := time.Now()
			ok, detail, sid := pingAgent(ctx, o, url, a)
			events <- pingDoneEvent{name: a.Name, ok: ok, detail: detail, took: time.Since(start)}
			if sid != "" { // the answer is already reported; the run ends when the Sessions are gone
				deleteSession(ctx, o, url, sid)
			}
		}(a)
	}
	pings.Wait()
}

// cliVersion reads kagent_version from the output of `kagent version --client`.
func cliVersion(out []byte) string {
	var v struct {
		Version string `json:"kagent_version"`
	}
	if i := bytes.IndexByte(out, '{'); i >= 0 {
		json.Unmarshal(out[i:], &v)
	}
	return strings.TrimPrefix(v.Version, "v")
}

// findKagent returns the kagent CLI to use. An older CLI (0.7.x) has other flags and cannot talk to the
// Platform, and it is often the first one on PATH, so the version is checked before any ping.
func findKagent(ctx context.Context, wanted, pinned string) (string, error) {
	pinned = strings.TrimPrefix(pinned, "v")
	candidates := []string{wanted}
	if wanted == "" {
		candidates = []string{"kagent"}
		if home, err := os.UserHomeDir(); err == nil {
			candidates = append(candidates, filepath.Join(home, ".local", "bin", "kagent"))
		}
	}
	var seen []string
	for _, c := range candidates {
		path, err := exec.LookPath(c)
		if err != nil {
			continue
		}
		vctx, cancel := context.WithTimeout(ctx, 10*time.Second)
		out, _ := exec.CommandContext(vctx, path, "version", "--client").Output()
		cancel()
		got := cliVersion(out)
		if pinned == "" || got == pinned {
			return path, nil
		}
		if got == "" {
			got = "an unknown version"
		}
		seen = append(seen, path+" is "+got)
	}
	if len(seen) == 0 {
		return "", errString("no kagent CLI; run: task install-kagent")
	}
	return "", errString("the kagent CLI must be " + pinned + " (" + strings.Join(seen, ", ") + "); run: task install-kagent")
}

var forwarding = regexp.MustCompile(`^Forwarding from 127\.0\.0\.1:(\d+) `)

// portForward opens one port-forward to the kagent controller for the whole run and returns its URL.
// The controller's API has no address outside the cluster. The forward ends when ctx is cancelled.
func portForward(ctx context.Context, kubeContext string) (string, error) {
	cmd := exec.CommandContext(ctx, "kubectl", "--context", kubeContext, "-n", agentNamespace,
		"port-forward", "svc/kagent-controller", ":8083")
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	out, err := cmd.StdoutPipe()
	if err != nil {
		return "", err
	}
	if err := cmd.Start(); err != nil {
		return "", err
	}
	port := make(chan string, 1)
	go func() {
		sc := bufio.NewScanner(out)
		for sc.Scan() {
			if m := forwarding.FindStringSubmatch(sc.Text()); m != nil {
				select {
				case port <- m[1]:
				default:
				}
			}
		}
		close(port)
		cmd.Wait()
	}()
	select {
	case p, ok := <-port:
		if !ok || p == "" {
			return "", errString(tail(stderr.String(), 160))
		}
		return "http://127.0.0.1:" + p, nil
	case <-time.After(30 * time.Second):
		return "", errString("no answer from kubectl port-forward after 30s")
	case <-ctx.Done():
		return "", ctx.Err()
	}
}

// kagentCLI runs the kagent CLI once against the forwarded controller.
func kagentCLI(ctx context.Context, o healthOptions, url string, args ...string) (string, error) {
	base := []string{"--api-url", url, "--gateway-url", url, "-n", agentNamespace,
		"--timeout", fmt.Sprintf("%.0fs", max(o.sla.Seconds(), 30))}
	cmd := exec.CommandContext(ctx, o.kagentBin, append(base, args...)...)
	// Its own process group, so a turn that passed its SLA is stopped with everything it started.
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error { return syscall.Kill(-cmd.Process.Pid, syscall.SIGTERM) }
	cmd.WaitDelay = 3 * time.Second
	out, err := cmd.CombinedOutput()
	return string(out), err
}

// pingAgent gives one Agent one turn inside the SLA: a new Session, one message, the answer. It
// returns the Session's id so the caller can delete it, also when the turn timed out.
func pingAgent(parent context.Context, o healthOptions, url string, a agentInfo) (ok bool, detail, sid string) {
	ctx, cancel := context.WithTimeout(parent, o.sla)
	defer cancel()
	late := "no answer within the SLA of " + seconds(o.sla)

	out, err := kagentCLI(ctx, o, url, "agent", "session", "create", "--agent", a.Name, "-o", "json")
	var created struct {
		Session struct{ ID string } `json:"session"`
	}
	if i := strings.Index(out, "{"); i >= 0 {
		json.Unmarshal([]byte(out[i:]), &created)
	}
	sid = created.Session.ID
	switch {
	case ctx.Err() == context.DeadlineExceeded:
		return false, late + " (no Session was created)", sid
	case err != nil || sid == "":
		why := tail(spaces.ReplaceAllString(out, " "), 160)
		if why == "" && err != nil {
			why = err.Error()
		}
		return false, "no Session: " + why, sid
	}
	prompt, expect := pingPrompt(a)
	out, err = kagentCLI(ctx, o, url, "agent", "invoke", "--session", sid, "--task", prompt, "--stream")
	if ctx.Err() == context.DeadlineExceeded {
		return false, late, sid
	}
	ok, detail = judgeReply(out, err, expect)
	return ok, detail, sid
}

// deleteSession removes a ping's Session. Right after a turn the Session writes its checkpoint and
// refuses the delete ("resource conflict", seen 2026-12-12), so it is tried again for a short while.
func deleteSession(parent context.Context, o healthOptions, url, sid string) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(parent), 40*time.Second)
	defer cancel()
	for try := 0; try < 10; try++ {
		if _, err := kagentCLI(ctx, o, url, "agent", "session", "delete", "--force", sid); err == nil {
			return
		}
		select {
		case <-time.After(2 * time.Second):
		case <-ctx.Done():
			return
		}
	}
}
