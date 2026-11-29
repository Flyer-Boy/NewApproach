"""
Is the graph ready for a demo? Read-only checks against Aura, one line each, and a verdict.

    python tools/demo_readiness.py                    # uses .env, like the agent
    python tools/demo_readiness.py --min-waiting 5 --max-waiting 30 --json

What a good demo needs, segment by segment (see DEMO.md):
  - the imported Northwind orders cleared, so fulfillment works on the simulation's own "CO-" orders;
  - a queue of POs waiting for approval, not empty and not overwhelming, with some above L1, for the what-if;
  - agents mode: the PO Creation loop stopped and resubmission off, so the agent and the UI may write;
  - restock recommendations and rejected POs, for the Procurement Assistant;
  - enough history for the stuck-orders simulation (the same rules as the Stuck orders screen), and stuck orders.

Each check is GREEN, AMBER (works, but not at its best) or RED (that demo segment won't work). Exit code: 0 green,
1 amber, 2 red. Nothing is written to the graph.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
for sub in ("agent", "kb", "sandbox"):
    sys.path.insert(0, str(ROOT / sub))

from model_templates import ModelTemplates  # noqa: E402
from procurement import (LIMITS, LOOP_CHECK, PACE_TITLE, RESTOCK_TITLE, RESUBMISSION_TITLE,  # noqa: E402
                         STUCK_TITLE, LOOP_WINDOW_MINUTES, Procurement)
from unblock import Pace, history_notes  # noqa: E402

GREEN, AMBER, RED = "GREEN", "AMBER", "RED"
RANK = {GREEN: 0, AMBER: 1, RED: 2}

IMPORTED_OPEN = """MATCH (:OrderStatusOpeN {Status:"Open"})-[:IS_OPEN_ORDER_STATE]->(o:Order)
WHERE NOT o.OrderID STARTS WITH $prefix
RETURN count(o) AS n"""

WAITING = """MATCH (:NewPoS)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder)-[i:HAS_PO_ITEM]->(p:Product)
WITH po, sum(i.POqt * (p.UnitPrice * i.POPriceDiscount)) AS cost
RETURN po.PONumber AS po, cost"""

PIPELINE = """CALL () { MATCH (:PriorityPoS)-[:IS_PRIORITY_PO_STATE]->(po) RETURN count(po) AS priorityWaitingForL3 }
CALL () { MATCH (:ApprovedPoS)-[:IS_APPROVED_PO_STATE]->(po) RETURN count(po) AS approved }
CALL () { MATCH (:SubmittedPoS)-[:IS_SUBMITTED_PO_STATE]->(po) RETURN count(po) AS submitted }
CALL () { MATCH (:RejectedPoS)-[:IS_REJECTED_PO_STATE]->(po) RETURN count(po) AS rejected }
CALL () { MATCH (:OrderStatusOpeN {Status:"Open"})-[:IS_OPEN_ORDER_STATE]->(o:Order) RETURN count(o) AS openOrders }
RETURN priorityWaitingForL3, approved, submitted, rejected, openOrders"""


def check(name: str, status: str, value, hint: str = "") -> dict:
    return {"check": name, "status": status, "value": value, "hint": hint}


def run_checks(aura, templates, mode: str, min_waiting: int, max_waiting: int) -> list[dict]:
    """aura: anything with .read(cypher, params) -> {"rows": [...]} or {"error": ...} (agent/aura.py's Aura)."""
    prm = Procurement.stuck_params()
    out: list[dict] = []

    def rows(cypher: str, params: dict | None = None) -> list[dict] | str:
        res = aura.read(cypher, params or {})
        return res["error"] if "error" in res else res.get("rows") or []

    # 1. Imported orders: until they are gone, they take the first deliveries and blur the simulation's history.
    r = rows(IMPORTED_OPEN, {"prefix": prm["orderIdPrefix"]})
    if isinstance(r, str):
        out.append(check("Imported orders still open", RED, None, f"couldn't check: {r}"))
    else:
        n = r[0]["n"] if r else 0
        out.append(check("Imported orders still open", GREEN if n == 0 else RED, n,
                         "" if n == 0 else "keep full mode running until this reaches 0"))

    # 2. The approval queue the what-if replays, split by the approval level each PO needs.
    w, lim = rows(WAITING), rows(LIMITS)
    if isinstance(w, str) or isinstance(lim, str):
        out.append(check("POs waiting for approval", AMBER, None, f"couldn't check: {w if isinstance(w, str) else lim}"))
    else:
        l1 = (lim[0].get("l1") if lim else None) or 0
        l2 = (lim[0].get("l2") if lim else None) or 0
        levels = {"L1": 0, "L2": 0, "L3": 0}
        for po in w:
            cost = po.get("cost") or 0
            levels["L1" if cost <= l1 else "L2" if cost <= l2 else "L3"] += 1
        n = len(w)
        above_l1 = levels["L2"] + levels["L3"]
        if n < min_waiting:
            status, hint = AMBER, (f"fewer than {min_waiting}: the what-if shows little; pause the PO Vetting loop "
                                   f"for a few minutes to build a queue")
        elif n > max_waiting:
            status, hint = AMBER, (f"more than {max_waiting}: let the PO Vetting loop drain it for a while "
                                   f"(or raise its --rate)")
        elif above_l1 == 0:
            status, hint = AMBER, "none above L1: a change to the limits shows no difference; let bigger POs arrive"
        else:
            status, hint = GREEN, ""
        out.append(check("POs waiting for approval", status, {"total": n, **levels}, hint))

    # 3. Agents mode: the loops the agent replaces must be off, or the agent and the UI refuse to write.
    lc = rows(LOOP_CHECK, {"m": LOOP_WINDOW_MINUTES})
    if isinstance(lc, str):
        out.append(check("Simulation PO writers stopped", RED, None, f"couldn't check: {lc}"))
    else:
        created = (lc[0].get("created") if lc else 0) or 0
        resub = (lc[0].get("resubmitted") if lc else 0) or 0
        value = {"createdLastMinutes": created, "resubmittedLastMinutes": resub, "minutes": LOOP_WINDOW_MINUTES}
        if mode != "agents":
            out.append(check("Simulation PO writers stopped", AMBER, value,
                             "SIMULATION_MODE is 'full': switch to agents mode (run_loops_agents.bat) before the "
                             "Procurement Assistant and Stuck orders segments"))
        elif created or resub:
            out.append(check("Simulation PO writers stopped", RED, value,
                             "stop the PO Creation loop and run PO Vetting with --no-resubmit, then wait a few minutes"))
        else:
            out.append(check("Simulation PO writers stopped", GREEN, value))

    # 4-5. Something for the Procurement Assistant to do.
    for title, label, hint in (
            (RESTOCK_TITLE, "Restock recommendations",
             "nothing to restock yet: in agents mode needs build up as customer orders keep arriving"),
            (RESUBMISSION_TITLE, "Rejected POs to resubmit or cancel",
             "none yet: rejections come from the PO Vetting loop; give it a few more minutes")):
        r = rows(templates.template_by_title(title)["cypher"])
        if isinstance(r, str):
            out.append(check(label, AMBER, None, f"couldn't check: {r}"))
        else:
            out.append(check(label, GREEN if r else AMBER, len(r), "" if r else hint))

    # 6-7. Stuck orders, and the history the simulation plays forward from (the Stuck orders screen's own rules).
    s = rows(templates.template_by_title(STUCK_TITLE)["cypher"],
             {k: prm[k] for k in ("windowDays", "stuckFactor", "maxOrders", "orderIdPrefix")})
    stuck = [] if isinstance(s, str) else s
    pids = sorted({l["ProductID"] for o in stuck for l in o.get("Lines") or []})
    p = rows(templates.template_by_title(PACE_TITLE)["cypher"],
             {"windowDays": prm["windowDays"], "productIds": pids, "orderIdPrefix": prm["orderIdPrefix"]})
    if isinstance(p, str):
        out.append(check("History for the simulation", AMBER, None, f"couldn't check: {p}"))
    else:
        row = p[0] if p else {}
        notes = history_notes(row, Pace(row))
        value = {"shippedOwn": row.get("ShippedOwn"), "observedHours": row.get("ObservedHours"),
                 "poDelivered": row.get("PODelivered")}
        out.append(check("History for the simulation", AMBER if notes else GREEN, value,
                         "; ".join(notes) + ("; the Stuck orders screen will warn and quantities come out low"
                                             if notes else "")))
    if isinstance(s, str):
        out.append(check("Stuck customer orders", AMBER, None, f"couldn't check: {s}"))
    else:
        out.append(check("Stuck customer orders", GREEN if stuck else AMBER, len(stuck),
                         "" if stuck else "none right now: nothing to unblock; wait, or raise the Customer Order rate"))

    # Context, not a pass/fail: where the rest of the pipeline stands.
    pl = rows(PIPELINE)
    if not isinstance(pl, str) and pl:
        out.append(check("Pipeline (for context)", GREEN, pl[0]))
    return out


def verdict(checks: list[dict]) -> str:
    return max((c["status"] for c in checks), key=RANK.get, default=GREEN)


def main() -> int:
    import os

    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[1] if __doc__ else None)
    ap.add_argument("--min-waiting", type=int, default=5, help="fewest POs waiting for approval for a good what-if")
    ap.add_argument("--max-waiting", type=int, default=30, help="most POs waiting for approval before it's too many")
    ap.add_argument("--json", action="store_true", help="print the checks as JSON")
    args = ap.parse_args()

    from dotenv import load_dotenv
    load_dotenv(ROOT / ".env")
    from aura import Aura

    aura = Aura()
    try:
        checks = run_checks(aura, ModelTemplates(), os.environ.get("SIMULATION_MODE", "full").strip().lower(),
                            args.min_waiting, args.max_waiting)
    finally:
        aura.close()
    v = verdict(checks)
    if args.json:
        print(json.dumps({"verdict": v, "checks": checks}, indent=2, default=str))
    else:
        for c in checks:
            print(f"[{c['status']:<5}] {c['check']}: {c['value']}")
            if c["hint"]:
                print(f"          {c['hint']}")
        print(f"\nVerdict: {v}" + {GREEN: " - ready for the demo.", AMBER: " - usable; see the hints above.",
                                    RED: " - a demo segment won't work yet; see the hints above."}[v])
    return RANK[v]


if __name__ == "__main__":
    sys.exit(main())
