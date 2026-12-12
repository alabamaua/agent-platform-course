package main

import (
	"context"
	"fmt"
	"io"
	"time"
)

// report prints a finished (or stopped) run as plain lines: STATUS, name, detail. It is what stays in
// the scrollback after the dashboard closes, and the whole output when there is no terminal.
func (s healthState) report(w io.Writer, o healthOptions) {
	line := func(ok bool, name, detail string) {
		status := "FAIL"
		if ok {
			status = "PASS"
		}
		fmt.Fprintf(w, "  %-5s %-20s %s\n", status, name, detail)
	}
	fmt.Fprintf(w, "Platform health: cluster %s, %s\n", o.cluster, time.Now().Format("2006-01-02 15:04:05 MST"))
	for i, c := range s.checks {
		if !c.done {
			line(false, checkNames[i], "not checked")
			continue
		}
		line(c.ok, checkNames[i], c.summary)
		for _, d := range c.details {
			fmt.Fprintf(w, "        %s\n", d)
		}
	}
	switch {
	case len(s.pings) == 0:
		fmt.Fprintf(w, "Ping: %s\n", s.pingNote)
	default:
		fmt.Fprintln(w, pingHeading(len(s.pings), o))
		for _, r := range s.pings {
			switch r.state {
			case pingOK, pingFailed:
				detail := r.detail
				if r.took > 0 {
					detail = seconds(r.took) + ", " + detail
				}
				line(r.state == pingOK, r.agent.Name, detail)
			default:
				line(false, r.agent.Name, "stopped before an answer")
			}
		}
		fmt.Fprintf(w, "  %d answered, %d failed, of %d Agents\n", s.count(pingOK), len(s.pings)-s.count(pingOK), len(s.pings))
	}
	if s.healthy() {
		fmt.Fprintln(w, "\nhealth: OK")
	} else {
		fmt.Fprintln(w, "\nhealth: FAIL")
	}
}

// runHealthPlain is the run without a dashboard (a pipe, CI, --plain): it waits for the end and prints the report.
func runHealthPlain(o healthOptions, w io.Writer) healthState {
	events := make(chan any, 256)
	go runHealth(context.Background(), o, events)
	var s healthState
	for !s.done {
		s.apply(<-events, time.Now())
	}
	s.report(w, o)
	return s
}
