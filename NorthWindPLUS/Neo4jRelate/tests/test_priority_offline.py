"""
Offline tests of the v2.3.4 priority POs in the simulation harness: the harness's own Cypher, run in a relate store
with the APOC lock lines removed (as sandbox/whatif.py does), on tests/toy_priority.py. No Neo4j Aura.

  python tests/test_priority_offline.py
"""
import re
import sys
from pathlib import Path

import relate

ROOT = Path(__file__).resolve().parent.parent
for sub in ("kb", "tests"):
    sys.path.insert(0, str(ROOT / sub))

from build_kb import HARNESS_FILE, IMPORT_FILE, load_harness  # noqa: E402
from toy_priority import TOY_PRIORITY  # noqa: E402

H = load_harness(HARNESS_FILE)


def strip(q: str) -> str:
    return "\n".join(l for l in q.split("\n") if "apoc.lock" not in l)


class Tx:
    """The slice of a Neo4j transaction that run_weighted_action uses, over a relate connection."""
    def __init__(self, conn):
        self.conn = conn

    def run(self, q, params=None):
        rows = list(self.conn.execute(strip(q), params or {}))
        return type("Result", (), {"single": lambda _self: rows[0] if rows else None})()


def fresh():
    conn = relate.connect(":memory:")
    conn.execute(TOY_PRIORITY)
    return conn


def q(conn, cypher, params=None):
    return list(conn.execute(cypher, params or {}))


def state(conn, po):
    rows = q(conn, """MATCH (c)-[r]->(:PurchaseOrder {PONumber:$po})
                      WHERE type(r) IN ["IS_NEW_PO_STATE","IS_PRIORITY_PO_STATE","IS_APPROVED_PO_STATE",
                                        "IS_SUBMITTED_PO_STATE","IS_REJECTED_PO_STATE","IS_CLOSED_PO_STATE"]
                      RETURN collect(type(r)) AS s""", {"po": po})
    return sorted(rows[0]["s"]) if rows else []


def main():
    results = []

    def check(name, cond):
        results.append(bool(cond))
        print(f"{'PASS' if cond else 'FAIL'}  {name}")

    po_actions = [a for a in H.PO_VETTING_ACTIONS if a.name != "po_resubmit"]

    # --- PO Vetting -----------------------------------------------------------------------------------------------
    conn = fresh(); tx = Tx(conn)
    name, rec = H.run_weighted_action(tx, po_actions)
    check("with normal and priority POs waiting, PO Vetting runs l3_approve_priority first", name == "l3_approve_priority")
    check("...on the oldest priority PO, even above the L3 limit (700,000 > 500,000)",
          rec and rec["PONumber"] == "PO-P-OLD" and round(rec["Cost"]) == 700000)
    check("...which moves from PriorityPoS to ApprovedPoS", state(conn, "PO-P-OLD") == ["IS_APPROVED_PO_STATE"])
    a = q(conn, """MATCH (:PurchaseOrder {PONumber:"PO-P-OLD"})-[ap:HAS_L3_PO_APPROVAL]->(e:Employee)
                   RETURN e.EmployeeID AS e, ap.Source AS src,
                          count{ (:PurchaseOrder {PONumber:"PO-P-OLD"})-[:HAS_L1_PO_APPROVAL|HAS_L2_PO_APPROVAL]->() } AS lower""")
    check("...approved by the Level3Approver (employee 14), Source simulation, with no L1 or L2 step",
          a and a[0]["e"] == "14" and a[0]["src"] == "simulation" and a[0]["lower"] == 0)
    name, rec = H.run_weighted_action(tx, po_actions)
    check("the next cycle takes the newer priority PO, still ahead of the normal queue",
          name == "l3_approve_priority" and rec["PONumber"] == "PO-P-NEW")
    name, rec = H.run_weighted_action(tx, po_actions)
    check("with no priority PO left, normal vetting resumes (PO-N1, an L1 action)",
          name.startswith("l1_") and rec["PONumber"] == "PO-N1")
    check("PriorityPoS is empty and keeps no state relationship", q(conn, "MATCH (:PriorityPoS)-[r]->() RETURN count(r) AS n")[0]["n"] == 0)
    conn.close()

    # --- RFQ, warehouse and finance: priority first, never rejected ----------------------------------------------
    conn = fresh(); tx = Tx(conn)
    for _ in range(2):
        H.run_weighted_action(tx, po_actions)            # approve both priority POs; PO-A1 (normal) is already approved
    name, rec = H.run_weighted_action(tx, H.RFQ_VETTING_ACTIONS)
    check("Buyer submits a priority PO before the normal PO-A1",
          name == "buyer_submit_po" and rec["PONumber"] in ("PO-P-OLD", "PO-P-NEW") and state(conn, "PO-A1") == ["IS_APPROVED_PO_STATE"])
    H.run_weighted_action(tx, H.RFQ_VETTING_ACTIONS)
    name, rec = H.run_weighted_action(tx, H.RFQ_VETTING_ACTIONS)
    check("...then keeps serving priority POs (submission, RFQ or its approval) while normal PO-A1 waits",
          name in ("buyer_submit_po", "supplier_submit_rfq", "rfq_approve") and (rec or {}).get("PONumber", "").startswith("PO-P")
          and state(conn, "PO-A1") == ["IS_APPROVED_PO_STATE"])
    rfq_reject = next(x for x in H.RFQ_VETTING_ACTIONS if x.name == "rfq_reject")
    seen = []
    for _ in range(8):
        out = H.run_weighted_action(tx, H.RFQ_VETTING_ACTIONS)
        if out is None:
            break
        seen.append((out[0], (out[1] or {}).get("PONumber")))
        if out[0] == "rfq_approve" and q(conn, """MATCH (po:PurchaseOrder)-[:HAS_APPROVED_RFQ]->() WHERE po.PONumber STARTS WITH "PO-P"
                                                     RETURN count(po) AS n""")[0]["n"] == 2:
            break
    approved = q(conn, """MATCH (po:PurchaseOrder)-[:HAS_APPROVED_RFQ]->() RETURN collect(po.PONumber) AS p""")[0]["p"]
    check("both priority RFQs get approved, and the normal PO-A1 hasn't moved yet",
          sorted(approved) == ["PO-P-NEW", "PO-P-OLD"] and state(conn, "PO-A1") == ["IS_APPROVED_PO_STATE"])
    rej = q(conn, "MATCH ()-[r:HAS_BUYER_RFQ_REJECTION]->() RETURN count(r) AS n")[0]["n"]
    check("no RFQ of a priority PO was rejected", rej == 0 and not any(n == "rfq_reject" for n, _ in seen))
    # a pending priority RFQ is never eligible for rejection: put one back into the "new RFQ" state and ask
    conn.execute("""MATCH (po:PurchaseOrder {PONumber:"PO-P-NEW"})-[:HAS_APPROVED_RFQ]->(rfq:RFQ), (po)-[:HAS_SUPPLIER_NEW_RFQ]->(pnr)
                    CREATE (pnr)-[:IS_SUPPLIER_NEW_RFQ]->(rfq)""")
    elig = list(conn.execute(strip(rfq_reject.eligibility_query)))[0]["EligibleCount"]
    check("rfq_reject's eligibility counts no RFQ of a priority PO", elig == 0)
    conn.execute("""MATCH (:PurchaseOrder {PONumber:"PO-P-NEW"})-[:HAS_SUPPLIER_NEW_RFQ]->()-[r:IS_SUPPLIER_NEW_RFQ]->() DELETE r""")

    # a normal PO with an approved RFQ, ready for the warehouse too: priority still goes first
    conn.execute("""MATCH (a:ApprovedPoS)-[r:IS_APPROVED_PO_STATE]->(po:PurchaseOrder {PONumber:"PO-A1"})-[poi:HAS_PO_ITEM]->(p),
                          (su:SubmittedPoS), (s:Supplier)-[:HAS_SUPPLIER_OPEN_POS]->(sop)
                    CREATE (su)-[:IS_SUBMITTED_PO_STATE {Date:datetime()}]->(po), (sop)-[:IS_SUPPLIER_OPEN_PO_STATE {Date:datetime()}]->(po),
                           (po)-[:HAS_APPROVED_RFQ {Date:datetime()}]->(rfq:RFQ {RFQNumber:"RFQ-A1"})-[:HAS_RFQ_ITEM {RFQqt: poi.POqt, RFQcost: 7.0}]->(p)
                    DELETE r""")
    order = []
    for _ in range(6):
        out = H.run_weighted_action(tx, H.WAREHOUSE_FINANCE_ACTIONS)
        if out is None:
            break
        order.append((out[0], out[1]["PONumber"]))
    pri_steps = [i for i, (_, po) in enumerate(order) if po.startswith("PO-P")]
    norm_steps = [i for i, (_, po) in enumerate(order) if po == "PO-A1"]
    check("Warehouse and Finance finish both priority POs before touching the normal one",
          len(pri_steps) == 4 and norm_steps and max(pri_steps) < min(norm_steps))
    check("the priority POs end closed", state(conn, "PO-P-OLD") == ["IS_CLOSED_PO_STATE"] and state(conn, "PO-P-NEW") == ["IS_CLOSED_PO_STATE"])
    check("PRIORITY_FOR survives the whole journey (so later steps could still tell)",
          q(conn, "MATCH (:PurchaseOrder)-[r:PRIORITY_FOR]->(:Order) RETURN count(r) AS n")[0]["n"] == 2)
    conn.close()

    # --- Every list of "stock on its way" includes priority POs ---------------------------------------------------
    files = [IMPORT_FILE, HARNESS_FILE, ROOT / "sandbox" / "unblock.py", ROOT / "agent" / "procurement.py",
             ROOT / "tools" / "demo_readiness.py"]
    missing = []
    for f in files:
        text = f.read_text(encoding="utf-8")
        for m in re.finditer(r"IS_NEW_PO_STATE\s*\|\s*IS_APPROVED_PO_STATE", text):
            missing.append(f"{f.name}: {text[max(0, m.start() - 40):m.end() + 30]!r}")
        for m in re.finditer(r"<-\[:IS_NEW_PO_STATE\]-\(:NewPoS\)\s*\n?\s*OR \((\w+)\)<-\[:IS_APPROVED_PO_STATE\]", text):
            missing.append(f"{f.name}: OR chain without priority near {m.group(0)[:60]!r}")
    check("no query lists the active PO states without IS_PRIORITY_PO_STATE" + (f" ({missing})" if missing else ""), not missing)
    # Neo4j's planner failed (VerifyBestPlan, an internal error) on an OPTIONAL MATCH that starts from an unnamed node and the
    # four-state union. Every "stock on its way" count must start from the product instead.
    unanchored = []
    for f in files:
        text = f.read_text(encoding="utf-8")
        unanchored += [f"{f.name}: {m.group(0)[:70]!r}" for m in re.finditer(r"OPTIONAL MATCH\s+\(\)-\[:IS_NEW_PO_STATE", text)]
    check("no OPTIONAL MATCH starts from an unnamed node and the PO state union (it trips Neo4j's planner)"
          + (f" ({unanchored})" if unanchored else ""), not unanchored)

    print(f"\n{sum(results)}/{len(results)} checks passed")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
