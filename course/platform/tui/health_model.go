package main

import (
	"context"
	"fmt"
	"strings"
	"time"

	"charm.land/bubbles/v2/spinner"
	tea "charm.land/bubbletea/v2"
	"charm.land/lipgloss/v2"
)

// The health dashboard: three check rows, then one row per Agent while its ping runs. It only shows
// what runHealth reports. When the run ends the program quits and main prints the report, so the
// result stays in the scrollback and the exit code says whether the Platform is healthy.

type pingState int

const (
	pingWaiting pingState = iota // not started: waiting for a free slot
	pingRunning
	pingOK
	pingFailed
)

type pingRow struct {
	agent   agentInfo
	state   pingState
	detail  string
	started time.Time
	took    time.Duration
}

type checkRow struct {
	done    bool
	ok      bool
	summary string
	details []string
}

// healthState is everything a run has reported so far. The dashboard and the plain output share it.
type healthState struct {
	checks   [checkCount]checkRow
	pings    []pingRow
	pingNote string
	listed   bool
	done     bool
}

// apply records one event from runHealth.
func (s *healthState) apply(ev any, now time.Time) {
	switch ev := ev.(type) {
	case checkEvent:
		s.checks[ev.check] = checkRow{done: true, ok: ev.ok, summary: ev.summary, details: ev.details}
	case pingListEvent:
		s.listed, s.pingNote = true, ev.note
		s.pings = make([]pingRow, len(ev.agents))
		for i, a := range ev.agents {
			s.pings[i] = pingRow{agent: a}
		}
	case pingStartEvent:
		if r := s.row(ev.name); r != nil {
			r.state, r.started = pingRunning, now
		}
	case pingDoneEvent:
		if r := s.row(ev.name); r != nil {
			r.state, r.detail, r.took = pingFailed, ev.detail, ev.took
			if ev.ok {
				r.state = pingOK
			}
		}
	case healthDoneEvent:
		s.done = true
	}
}

func (s *healthState) row(name string) *pingRow {
	for i := range s.pings {
		if s.pings[i].agent.Name == name {
			return &s.pings[i]
		}
	}
	return nil
}

func (s healthState) count(state pingState) int {
	n := 0
	for _, r := range s.pings {
		if r.state == state {
			n++
		}
	}
	return n
}

// healthy is the verdict: every check passed and every pinged Agent answered.
func (s healthState) healthy() bool {
	for _, c := range s.checks {
		if !c.ok {
			return false
		}
	}
	return s.done && s.count(pingOK) == len(s.pings)
}

type healthModel struct {
	opts          healthOptions
	state         healthState
	ctx           context.Context
	cancel        context.CancelFunc
	events        chan any
	spinner       spinner.Model
	width, height int
	start, now    time.Time
	aborted       bool
	closing       bool
}

func newHealthModel(o healthOptions) healthModel {
	ctx, cancel := context.WithCancel(context.Background())
	return healthModel{
		opts: o, ctx: ctx, cancel: cancel, events: make(chan any, 256),
		spinner: spinner.New(spinner.WithSpinner(spinner.MiniDot)),
		start:   time.Now(), now: time.Now(),
	}
}

type healthEventMsg struct{ ev any }

func (m healthModel) next() tea.Cmd {
	return func() tea.Msg { return healthEventMsg{<-m.events} }
}

func (m healthModel) Init() tea.Cmd {
	run := func() tea.Msg { go runHealth(m.ctx, m.opts, m.events); return nil }
	return tea.Batch(m.spinner.Tick, run, m.next())
}

func (m healthModel) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
	case tea.KeyPressMsg:
		switch msg.String() {
		case "ctrl+c", "q", "esc":
			m.aborted = !m.state.done
			m.closing = true
			m.cancel()
			return m, tea.Quit
		}
	case spinner.TickMsg:
		var cmd tea.Cmd
		m.now = time.Now()
		m.spinner, cmd = m.spinner.Update(msg)
		return m, cmd
	case healthEventMsg:
		m.now = time.Now()
		m.state.apply(msg.ev, m.now)
		if m.state.done {
			m.closing = true
			return m, tea.Quit
		}
		return m, m.next()
	}
	return m, nil
}

func (m healthModel) View() tea.View {
	frame := m.render()
	if m.closing { // the report that main prints replaces the dashboard, so the result is on screen once
		frame = ""
	}
	v := tea.NewView(frame)
	v.WindowTitle = "Platform health: " + m.opts.cluster
	return v
}

// pingHeading says what the ping does, for the dashboard and the report.
func pingHeading(agents int, o healthOptions) string {
	together := "all at the same time"
	if o.parallel > 0 && o.parallel < agents {
		together = fmt.Sprintf("%d at a time", o.parallel)
	}
	return fmt.Sprintf("Ping: one turn for each of %d Agents, %s; no answer within %s fails", agents, together, seconds(o.sla))
}

func seconds(d time.Duration) string { return fmt.Sprintf("%.0fs", d.Seconds()) }

func (m healthModel) render() string {
	width := m.width
	if width <= 0 {
		width = 100
	}
	clip := func(s string, room int) string {
		if r := []rune(s); room > 1 && len(r) > room {
			return string(r[:room-1]) + "…"
		}
		return s
	}
	var b strings.Builder
	b.WriteString(titleStyle.Render("Platform health: "+m.opts.cluster) + dimStyle.Render("   "+seconds(m.now.Sub(m.start))) + "\n\n")
	for i, c := range m.state.checks {
		switch {
		case !c.done:
			fmt.Fprintf(&b, "  %s %-13s %s\n", m.spinner.View(), checkNames[i], dimStyle.Render("asking the cluster"))
		case c.ok:
			b.WriteString(okStyle.Render(fmt.Sprintf("  ✓ %-13s %s", checkNames[i], c.summary)) + "\n")
		default:
			b.WriteString(errStyle.Render(fmt.Sprintf("  ✗ %-13s %s", checkNames[i], c.summary)) + "\n")
			for j, d := range c.details {
				if j == 4 && len(c.details) > 5 {
					b.WriteString(dimStyle.Render(fmt.Sprintf("      and %d more", len(c.details)-4)) + "\n")
					break
				}
				b.WriteString(dimStyle.Render("      "+clip(d, width-8)) + "\n")
			}
		}
	}
	b.WriteString("\n")
	s := m.state
	switch {
	case !s.listed:
		b.WriteString(dimStyle.Render("  Ping: after the checks") + "\n")
	case len(s.pings) == 0:
		b.WriteString(dimStyle.Render("  Ping: "+s.pingNote) + "\n")
	default:
		head := "  " + pingHeading(len(s.pings), m.opts)
		b.WriteString(focusStyle.Render(clip(head, width-1)) + "\n")
		tally := fmt.Sprintf("  %d answered · %d failed · %d running · %d waiting",
			s.count(pingOK), s.count(pingFailed), s.count(pingRunning), s.count(pingWaiting))
		b.WriteString(dimStyle.Render(tally) + "\n\n")
		nameWidth := 8
		for _, r := range s.pings {
			nameWidth = max(nameWidth, lipgloss.Width(r.agent.Name))
		}
		for _, r := range s.pings {
			label := fmt.Sprintf("%-*s  %-15s", nameWidth, r.agent.Name, r.agent.Harness)
			room := width - lipgloss.Width(label) - 14
			switch r.state {
			case pingWaiting:
				b.WriteString(dimStyle.Render(fmt.Sprintf("  · %s  %5s  waiting for a free slot", label, "")) + "\n")
			case pingRunning:
				age := m.now.Sub(r.started)
				style := lipgloss.NewStyle()
				if age > m.opts.sla*3/4 {
					style = warnStyle
				}
				fmt.Fprintf(&b, "  %s %s\n", m.spinner.View(), style.Render(fmt.Sprintf("%s  %5s  no answer yet", label, seconds(age))))
			case pingOK:
				b.WriteString(okStyle.Render(fmt.Sprintf("  ✓ %s  %5s  %s", label, seconds(r.took), clip(r.detail, room))) + "\n")
			case pingFailed:
				b.WriteString(errStyle.Render(fmt.Sprintf("  ✗ %s  %5s  %s", label, seconds(r.took), clip(r.detail, room))) + "\n")
			}
		}
	}
	b.WriteString("\n" + dimStyle.Render("  q stops the run"))
	return b.String()
}
