"""
Offline tests of tools/demo_readiness.py: each check on the toy stuck-orders graph (tests/toy_stuck.py), and the
changes that flip it. No Neo4j Aura: a relate store stands in for it.

  python tests/test_demo_readiness_offline.py
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
for sub in ("agent", "kb", "tests", "sandbox", "tools"):
    sys.path.insert(0, str(ROOT / sub))

import demo_readiness as d  # noqa: E402
from test_unblock_offline import T, StandIn  # noqa: E402


class Reader:
    """The .read() interface of agent/aura.py's Aura, over a relate store."""
    def __init__(self, stand_in):
        self.s = stand_in

    def read(self, cypher, params=None):
        try:
            return {"rows": self.s.q(cypher, params)}
        except Exception as exc:
            return {"error": f"{type(exc).__name__}: {exc}"}


def run(extra=None, mode="agents", lo=5, hi=30):
    s = StandIn(extra)
    try:
        checks = d.run_checks(Reader(s), T, mode, lo, hi)
    finally:
        s.conn.close()
    return {c["check"]: c for c in checks}, d.verdict(checks)


# Six POs waiting for approval: 3 under L1 (5000), 2 in L2 (to 12500), 1 in L3. Chai costs 10 on the toy.
QUEUE = """MATCH (n:NewPoS), (p:Product {ProductName:"Chai"})
UNWIND [["PO-Q1", 10], ["PO-Q2", 20], ["PO-Q3", 30], ["PO-Q4", 600], ["PO-Q5", 800], ["PO-Q6", 1500]] AS q
CREATE (n)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder {PONumber: q[0]})-[:HAS_PO_ITEM {POqt: q[1], POPriceDiscount: 1.0}]->(p)"""
CLEAR_IMPORTED = """MATCH (:OrderStatusOpeN)-[r:IS_OPEN_ORDER_STATE]->(o:Order {OrderID:"10999"}) DELETE r"""
LOOP_ON = """MATCH (e:Employee) WITH e LIMIT 1
CREATE (:PurchaseOrder {PONumber:"PO-SIM"})-[:PO_CREATED_BY {Source:"simulation", Date: datetime()}]->(e)"""


def main():
    results = []

    def check(name, cond):
        results.append(bool(cond))
        print(f"{'PASS' if cond else 'FAIL'}  {name}")

    c, v = run()
    check("the toy as loaded: imported order 10999 still open -> RED", c["Imported orders still open"]["status"] == "RED"
          and c["Imported orders still open"]["value"] == 1)
    check("one PO waiting is below the minimum of 5 -> AMBER, with a hint to build a queue",
          c["POs waiting for approval"]["status"] == "AMBER" and c["POs waiting for approval"]["value"]["total"] == 1
          and "pause the PO Vetting loop" in c["POs waiting for approval"]["hint"])
    check("agents mode, no simulated PO written in the last 3 minutes -> writers stopped GREEN",
          c["Simulation PO writers stopped"]["status"] == "GREEN")
    check("restock recommendations found -> GREEN; no rejected POs -> AMBER",
          c["Restock recommendations"]["status"] == "GREEN" and c["Rejected POs to resubmit or cancel"]["status"] == "AMBER")
    check("thin history (24 own orders shipped) -> AMBER, with the Stuck orders screen's own warning",
          c["History for the simulation"]["status"] == "AMBER" and c["History for the simulation"]["value"]["shippedOwn"] == 24
          and "24 of the simulation's own orders" in c["History for the simulation"]["hint"])
    check("CO-BIG-1 is stuck -> GREEN", c["Stuck customer orders"]["status"] == "GREEN" and c["Stuck customer orders"]["value"] == 1)
    check("the verdict is the worst check: RED", v == "RED")

    c, v = run(CLEAR_IMPORTED)
    check("once 10999 is no longer open, imported orders -> GREEN and the verdict improves to AMBER",
          c["Imported orders still open"]["status"] == "GREEN" and v == "AMBER")

    c, _ = run(QUEUE)
    q = c["POs waiting for approval"]
    check("7 POs waiting, split by the limits on the role nodes (L1 4, L2 2, L3 1) -> GREEN",
          q["status"] == "GREEN" and q["value"] == {"total": 7, "L1": 4, "L2": 2, "L3": 1})
    c, _ = run(QUEUE, hi=6)
    check("...but above --max-waiting 6 -> AMBER, with a hint to drain it",
          c["POs waiting for approval"]["status"] == "AMBER" and "drain" in c["POs waiting for approval"]["hint"])
    c, _ = run(QUEUE.replace('["PO-Q4", 600], ["PO-Q5", 800], ["PO-Q6", 1500]', '["PO-Q4", 40], ["PO-Q5", 50]'))
    check("enough POs but none above L1 -> AMBER: a change to the limits would show no difference",
          c["POs waiting for approval"]["status"] == "AMBER" and "none above L1" in c["POs waiting for approval"]["hint"])

    c, _ = run(LOOP_ON)
    check("agents mode with a simulated PO created just now -> writers RED (the agent and the UI would refuse)",
          c["Simulation PO writers stopped"]["status"] == "RED" and c["Simulation PO writers stopped"]["value"]["createdLastMinutes"] == 1)
    c, _ = run(mode="full")
    check("full mode -> writers AMBER, with a hint to switch to agents mode before the procurement segments",
          c["Simulation PO writers stopped"]["status"] == "AMBER" and "agents mode" in c["Simulation PO writers stopped"]["hint"])

    print(f"\n{sum(results)}/{len(results)} checks passed")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
