# Preparing a live demo

How to bring a freshly loaded NorthWind PLUS graph into a good state for a demo of the agent, the web UI and the
stuck-orders simulation, and how to check it's there. `tools/demo_readiness.py` does the checking.

## The state to aim for

| What | Why the demo needs it | Target (readiness check) |
|---|---|---|
| Imported Northwind orders | Until they're gone, they take the first deliveries and blur the history | 0 still open |
| POs waiting for approval | The what-if replays this queue; empty shows nothing, a flood takes too long to explain | 5 to 30, some above L1 |
| Simulation PO writers | In agents mode the agent and the UI refuse to write while the PO Creation loop or resubmission runs | none in the last 3 minutes |
| Restock recommendations | Something for the Procurement Assistant to raise | at least 1 |
| Rejected POs | Something to resubmit or cancel | at least 1 |
| History | The stuck-orders simulation plays forward from it | 30 own orders shipped, 6 hours, a PO delivered |
| Stuck customer orders | Something to unblock | at least 1 |

The history thresholds are the ones the Stuck orders screen uses for its warning, and the queue range can be changed:
`python tools/demo_readiness.py --min-waiting 5 --max-waiting 30`.

## Timeline

The simulation measures history over the last 3 days (`STUCK_WINDOW_DAYS`), so the warm-up can run the day before.
The durations below are estimates: time them in a rehearsal and write your own numbers here.

### The day before: load and warm up (full mode)

1. Load the model as in the README's Quick start (step 0): the import script's lines 121–1200, then the GRAPH TYPE.
2. Set `SIMULATION_MODE=full` in `.env` and start `run_loops_full.bat`.
3. Leave it running for several hours. Run the readiness check now and then: *Imported orders still open* should
   reach 0, and *History for the simulation* should turn GREEN (6 hours of history, 30 own orders shipped).
4. Stop the loops (Ctrl+C in each window) when both are GREEN. Nothing is lost: the graph is the business.

### About an hour before: switch to agents mode

5. Set `SIMULATION_MODE=agents` and start `run_loops_agents.bat` (five loops: no PO Creation, PO Vetting with
   `--no-resubmit`). From now on, new restock needs and rejected POs wait for a person.
6. Shape the approval queue with the PO Vetting loop:
   - too few POs waiting: pause it (Ctrl+C) for a few minutes, then start it again;
   - too many: let it run, or raise its `--rate`.
7. Don't switch too early: with no PO Creation loop, stock runs down as customer orders keep arriving, and the
   number of stuck orders grows. One stuck order is enough; a dozen makes the screen hard to read.

**Or switch on stage, without restarting the other loops.** To show the live questions and the what-if with all six
loops running, then hand PO creation to a person:

- Before the demo: start `run_loops_full.bat` with `SIMULATION_MODE=agents` already set in `.env` and in the notebook
  (live questions and what-ifs work in either mode, and the agent refuses to create POs while the loop still runs).
  Also start `run_vetting_standby.bat` and leave its window waiting, without pressing ENTER.
- After the what-if: Ctrl+C in the PO Creation and PO Vetting windows, and close both. Press ENTER in the standby
  window: PO Vetting runs again, with `--no-resubmit`. You're now in the state `run_loops_agents.bat` gives.
- Wait about 3 minutes before creating POs through the agent or the UI. A create in that window is refused ("the PO
  Creation loop still seems to be running"), which shows the governance live.

### 15 minutes before

8. `python tools/demo_readiness.py`: aim for GREEN. AMBER on a segment you won't show is fine.
9. Start the front ends you'll use and sign in once, so nothing loads for the first time on stage:
   - terminal agent: `python agent/agent.py --as-employee 16 --mode agents` (Procurement Assistant);
   - web UI: `run_ui.bat`, then sign in as a Procurement Assistant;
   - a second terminal signed in as `--as-employee 25` (policy admin) for the what-if and the limit change.
10. Close anything that shows `.env` or an API key.

## The demo, segment by segment

| Talk segment | Show | Readiness checks it relies on |
|---|---|---|
| The agent's memory | Ask a question that has a template, then one that doesn't (see *Things to ask*) | none |
| Governed change and what-if | As employee 25: *What would happen to the approval queue if we raised L1 to 8000 and L2 to 20000?*, then the change and its `PolicyChange` | POs waiting for approval |
| A person and the agent run purchasing | *What needs restocking?* in the terminal, then the same job in the web UI | Writers stopped, restock, rejected POs |
| Playing the business forward | Web UI, Stuck orders: run the simulation, compare naive and simulated quantities | History, stuck orders |

## If something goes wrong on the day

- **Aura unreachable or slow:** play the recorded clips. Record each segment during the rehearsal, in the state above.
- **No stuck orders right now:** wait a few minutes, or show the clip. Raising the Customer Order rate creates more
  orders, but only after a while.
- **Everything offline:** `python tests/serve_toy_ui.py stuck` runs the web UI on the toy graph, with no Aura and no
  API key; the Stuck orders screen works there (canned AI drafts).

## After the demo

Switch back to full mode (`SIMULATION_MODE=full`, `run_loops_full.bat`) to keep the business running unattended,
or stop the loops.
