// platform-tui is a terminal front end for bootstrap/bootstrap.sh: a form for the choices, the
// bootstrap output while it runs, then the ArgoCD Applications until they are Synced and Healthy.
// It holds no install logic of its own. Start it with bootstrap/bootstrap-tui.sh.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	tea "charm.land/bubbletea/v2"
	"github.com/charmbracelet/x/term"
)

func osEnviron() []string { return os.Environ() }

func main() {
	if len(os.Args) > 1 && os.Args[1] == "health" {
		os.Exit(healthMain(os.Args[2:]))
	}
	watch := flag.Bool("watch", false, "skip the install and show the Applications of a cluster that exists")
	cluster := flag.String("cluster", os.Getenv("CLUSTER"), "kind cluster name (default platform)")
	flag.Parse()

	root := platformRoot()
	envFile := os.Getenv("ENV_FILE")
	if envFile == "" {
		envFile = filepath.Join(root, ".env")
	}
	if !term.IsTerminal(os.Stdout.Fd()) || !term.IsTerminal(os.Stdin.Fd()) {
		fmt.Fprintln(os.Stderr, "platform-tui needs a terminal. In a script or a pipe use ./bootstrap/bootstrap.sh (same variables).")
		os.Exit(2)
	}
	final, err := tea.NewProgram(newModel(root, loadEnvironment(envFile), *cluster, *watch)).Run()
	if err != nil {
		fmt.Fprintln(os.Stderr, "platform-tui:", err)
		os.Exit(1)
	}
	m, _ := final.(model)
	m.cancel()
	switch {
	case m.failed:
		for _, l := range m.lines[max(0, len(m.lines)-25):] {
			fmt.Println(l)
		}
		fmt.Fprintln(os.Stderr, "\nbootstrap.sh failed:", m.runErr)
		os.Exit(1)
	case m.finished:
		fmt.Printf("The Platform is installed: %d Applications Synced and Healthy.\n\n%s", len(m.apps), m.summary())
	case m.stage == stageWatch:
		fmt.Printf("ArgoCD is still installing (%d of %d Applications ready). Look again with:\n  ./bootstrap/bootstrap-tui.sh --watch\n",
			countReady(m.apps), len(m.apps))
	}
}

// healthMain is `platform-tui health`: the dashboard on a terminal, plain lines otherwise. Each flag
// has a variable of the same meaning, which is what `task health` passes. Exit code 0: healthy.
func healthMain(args []string) int {
	env := func(name, fallback string) string {
		if v := os.Getenv(name); v != "" {
			return v
		}
		return fallback
	}
	fs := flag.NewFlagSet("health", flag.ExitOnError)
	cluster := fs.String("cluster", env("CLUSTER", "platform"), "kind cluster name")
	agents := fs.String("agents", os.Getenv("AGENTS"), "ping only these Agents (names separated by spaces or commas)")
	noPing := fs.Bool("no-ping", os.Getenv("PING") == "0", "only the checks, no model calls")
	sla := fs.String("sla", env("SLA", "120s"), "how long one Agent has to answer (a duration like 90s, or seconds)")
	parallel := fs.Int("parallel", 0, "pings at the same time (0: all)")
	plain := fs.Bool("plain", false, "plain lines, no dashboard")
	fs.Parse(args)

	if n, err := strconv.Atoi(*sla); err == nil {
		*sla = strconv.Itoa(n) + "s"
	}
	limit, err := time.ParseDuration(*sla)
	if err != nil || limit < time.Second {
		fmt.Fprintf(os.Stderr, "SLA=%s: use a duration of one second or more, for example 120s\n", *sla)
		return 2
	}
	if *parallel == 0 {
		*parallel, _ = strconv.Atoi(os.Getenv("PARALLEL"))
	}
	o := healthOptions{
		cluster: *cluster, kagentBin: os.Getenv("KAGENT_BIN"), cliVersion: lockValue(platformRoot(), "kagentCli", "version"), ping: !*noPing, sla: limit, parallel: *parallel,
		only: strings.FieldsFunc(*agents, func(r rune) bool { return r == ' ' || r == ',' }),
	}
	if *plain || !term.IsTerminal(os.Stdout.Fd()) || !term.IsTerminal(os.Stdin.Fd()) {
		if runHealthPlain(o, os.Stdout).healthy() {
			return 0
		}
		return 1
	}
	final, err := tea.NewProgram(newHealthModel(o)).Run()
	if err != nil {
		fmt.Fprintln(os.Stderr, "platform-tui health:", err)
		return 1
	}
	m, _ := final.(healthModel)
	m.cancel()
	m.state.report(os.Stdout, o)
	if m.aborted {
		fmt.Fprintln(os.Stderr, "stopped before the end")
		return 1
	}
	if m.state.healthy() {
		return 0
	}
	return 1
}

// lockValue reads one string from platform-lock.json, for example lockValue(root, "kagentCli", "version").
func lockValue(root string, path ...string) string {
	raw, err := os.ReadFile(filepath.Join(root, "platform-lock.json"))
	if err != nil {
		return ""
	}
	var node any
	if json.Unmarshal(raw, &node) != nil {
		return ""
	}
	for _, key := range path {
		m, ok := node.(map[string]any)
		if !ok {
			return ""
		}
		node = m[key]
	}
	s, _ := node.(string)
	return s
}
