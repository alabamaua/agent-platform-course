package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"
	"time"

	tea "charm.land/bubbletea/v2"
)

func TestPodProblems(t *testing.T) {
	raw := []byte(`{"items":[
	 {"metadata":{"namespace":"a","name":"ok"},"status":{"phase":"Running","containerStatuses":[{"name":"c","ready":true}]}},
	 {"metadata":{"namespace":"a","name":"job"},"status":{"phase":"Succeeded","containerStatuses":[{"name":"c","ready":false}]}},
	 {"metadata":{"namespace":"b","name":"crash"},"status":{"phase":"Running","containerStatuses":[
	   {"name":"dex","ready":false,"restartCount":4,"state":{"waiting":{"reason":"CrashLoopBackOff"}}}]}},
	 {"metadata":{"namespace":"b","name":"pending"},"status":{"phase":"Pending"}}]}`)
	total, bad, err := podProblems(raw)
	if err != nil || total != 4 || len(bad) != 2 {
		t.Fatalf("total %d, bad %v, err %v", total, bad, err)
	}
	if bad[0] != "b/crash: Running (dex CrashLoopBackOff, 4 restarts)" || bad[1] != "b/pending: Pending" {
		t.Errorf("bad = %q", bad)
	}
}

func TestParseAgents(t *testing.T) {
	raw := []byte(`{"items":[
	 {"metadata":{"name":"zeta"},"spec":{"harnessRef":{"name":"workflow"}},"status":{"conditions":[{"type":"Accepted","status":"True"},{"type":"Ready","status":"True"}]}},
	 {"metadata":{"name":"alpha"},"spec":{"harnessRef":{"name":"kagent-default"}},"status":{"conditions":[{"type":"Ready","status":"False","message":"waiting for the snapshot"}]}},
	 {"metadata":{"name":"new"}}]}`)
	agents, err := parseAgents(raw)
	if err != nil || len(agents) != 3 {
		t.Fatalf("agents %v, err %v", agents, err)
	}
	if a := agents[0]; a.Name != "alpha" || a.Ready || a.NotReady != "waiting for the snapshot" {
		t.Errorf("alpha = %+v", a)
	}
	if a := agents[1]; a.Name != "new" || a.Ready || a.NotReady != "no Ready condition" {
		t.Errorf("new = %+v", a)
	}
	if a := agents[2]; a.Name != "zeta" || !a.Ready || a.Harness != "workflow" {
		t.Errorf("zeta = %+v", a)
	}
}

func TestPingPromptAndJudge(t *testing.T) {
	prompt, expect := pingPrompt(agentInfo{Name: "k8s-agent", Harness: "kagent-default"})
	if expect != "PONG-K8S_AGENT" || !strings.HasSuffix(prompt, expect) {
		t.Errorf("prompt %q, expect %q", prompt, expect)
	}
	if _, expect := pingPrompt(agentInfo{Name: "llm-router", Harness: "workflow"}); expect != "" {
		t.Errorf("a workflow agent must not be asked for a codeword, got %q", expect)
	}
	cases := []struct {
		out    string
		err    error
		expect string
		ok     bool
	}{
		{"  pong-k8s_agent\n", nil, "PONG-K8S_AGENT", true},
		{"I cannot do that", nil, "PONG-K8S_AGENT", false},
		{"PONG-K8S_AGENT then TASK_STATE_FAILED", nil, "PONG-K8S_AGENT", false},
		{"PONG-K8S_AGENT", errors.New("exit status 1"), "PONG-K8S_AGENT", false},
		{"Yes, it is.", nil, "", true},
		{" \n", nil, "", false},
	}
	for _, c := range cases {
		if ok, detail := judgeReply(c.out, c.err, c.expect); ok != c.ok {
			t.Errorf("judgeReply(%q, %v, %q) = %v (%s), want %v", c.out, c.err, c.expect, ok, detail, c.ok)
		}
	}
}

func TestSelectAgents(t *testing.T) {
	all := []agentInfo{{Name: "a"}, {Name: "b"}}
	if chosen, unknown := selectAgents(all, nil); len(chosen) != 2 || unknown != nil {
		t.Errorf("no filter: %v %v", chosen, unknown)
	}
	chosen, unknown := selectAgents(all, []string{"b", "nope"})
	if len(chosen) != 1 || chosen[0].Name != "b" || len(unknown) != 1 || unknown[0] != "nope" {
		t.Errorf("filter: %v %v", chosen, unknown)
	}
}

func TestCliVersion(t *testing.T) {
	if v := cliVersion([]byte(`{"build_date":"2026-11-12","kagent_version":"1.0.1"}`)); v != "1.0.1" {
		t.Errorf("v = %q", v)
	}
	if v := cliVersion([]byte("not json")); v != "" {
		t.Errorf("v = %q", v)
	}
}

// One run as the dashboard sees it: the checks, the list, an answer, a miss of the SLA, the end.
func TestHealthModelRun(t *testing.T) {
	m := newHealthModel(healthOptions{cluster: "platform", ping: true, sla: 120 * time.Second})
	defer m.cancel()
	send := func(ev any) tea.Cmd {
		next, cmd := m.Update(healthEventMsg{ev})
		m = next.(healthModel)
		return cmd
	}
	send(checkEvent{check: checkApps, ok: true, summary: "29 of 29 Synced and Healthy"})
	send(checkEvent{check: checkPods, ok: true, summary: "66 of 66 ready"})
	send(checkEvent{check: checkAgents, ok: true, summary: "2 of 2 Ready"})
	send(pingListEvent{agents: []agentInfo{{Name: "hello", Ready: true}, {Name: "slow", Ready: true}}})
	send(pingStartEvent{name: "hello"})
	send(pingStartEvent{name: "slow"})
	if m.state.count(pingRunning) != 2 || !strings.Contains(m.render(), "no answer yet") {
		t.Fatalf("two pings must be running:\n%s", m.render())
	}
	send(pingDoneEvent{name: "hello", ok: true, detail: "answered PONG-HELLO", took: 3 * time.Second})
	send(pingDoneEvent{name: "slow", detail: "no answer within the SLA of 120s", took: 120 * time.Second})
	if m.state.healthy() {
		t.Error("not healthy before the run has ended")
	}
	if cmd := send(healthDoneEvent{}); cmd == nil {
		t.Error("the end of the run must quit the program")
	}
	if m.state.healthy() || m.state.count(pingFailed) != 1 || m.aborted {
		t.Errorf("one failed ping must fail the run: %+v", m.state)
	}
	var out bytes.Buffer
	m.state.report(&out, m.opts)
	for _, want := range []string{"PASS  hello", "FAIL  slow", "no answer within the SLA of 120s", "health: FAIL"} {
		if !strings.Contains(out.String(), want) {
			t.Errorf("the report lacks %q:\n%s", want, out.String())
		}
	}
}

func TestHealthVerdict(t *testing.T) {
	var s healthState
	for i := range s.checks {
		s.apply(checkEvent{check: i, ok: true}, time.Now())
	}
	s.apply(pingListEvent{note: "skipped (PING=0)"}, time.Now())
	s.apply(healthDoneEvent{}, time.Now())
	if !s.healthy() {
		t.Error("three good checks and no pings is healthy")
	}
	s.apply(checkEvent{check: checkPods, summary: "1 of 3 are not ready"}, time.Now())
	if s.healthy() {
		t.Error("a failed check is not healthy")
	}
}

// Quitting while pings run stops the run and is not a pass.
func TestHealthModelQuit(t *testing.T) {
	m := newHealthModel(healthOptions{cluster: "platform", sla: time.Minute})
	next, cmd := m.Update(tea.KeyPressMsg{Code: 'q', Text: "q"})
	if hm := next.(healthModel); !hm.aborted || cmd == nil || hm.ctx.Err() == nil {
		t.Errorf("q must stop the run: aborted %v, ctx %v", hm.aborted, hm.ctx.Err())
	}
}
