"""
Offline test of the "PO and RFQ decision trace" read template (added after v2.3.4's first release): the template as
written in the import script, run in a relate store on a small graph of three closed POs whose decisions interleave in
time. No Neo4j Aura.

  python tests/test_decision_trace_offline.py
"""
import sys
from pathlib import Path

import relate

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "kb"))

from model_templates import seed_templates  # noqa: E402

# Three closed POs. Their decisions interleave in time (PO-B's are between PO-A's), so a trace sorted only by date
# would mix them. PO-C closed first and has an RFQ that was rejected, then a second one approved.
TOY = """
CREATE (closed:ClosedPoS {Name:"ClosedPoS"}),
  (e12:Employee {EmployeeID:"12"}), (e16:Employee {EmployeeID:"16"}), (e20:Employee {EmployeeID:"20"}),
  (e22:Employee {EmployeeID:"22"}),
  (a:PurchaseOrder {PONumber:"PO-A"}), (b:PurchaseOrder {PONumber:"PO-B"}), (c:PurchaseOrder {PONumber:"PO-C"}),
  (closed)-[:IS_CLOSED_PO_STATE {Date:datetime("2026-12-10T10:30:00Z")}]->(a),
  (closed)-[:IS_CLOSED_PO_STATE {Date:datetime("2026-12-10T10:20:00Z")}]->(b),
  (closed)-[:IS_CLOSED_PO_STATE {Date:datetime("2026-12-10T09:00:00Z")}]->(c),
  (a)-[:PO_CREATED_BY {Date:datetime("2026-12-10T10:00:00Z"), Source:"ui", Justification:"restock"}]->(e16),
  (b)-[:PO_CREATED_BY {Date:datetime("2026-12-10T10:01:00Z"), Source:"simulation"}]->(e16),
  (a)-[:HAS_L1_PO_APPROVAL {Date:datetime("2026-12-10T10:02:00Z"), Source:"simulation", Comment:"ok"}]->(e12),
  (b)-[:HAS_L1_PO_APPROVAL {Date:datetime("2026-12-10T10:03:00Z"), Source:"simulation"}]->(e12),
  (b)-[:HAS_FINANCE_PAYMENT {Date:datetime("2026-12-10T10:20:00Z"), Source:"simulation"}]->(e22),
  (a)-[:HAS_FINANCE_PAYMENT {Date:datetime("2026-12-10T10:30:00Z"), Source:"simulation"}]->(e22),
  (c)-[:PO_CREATED_BY {Date:datetime("2026-12-10T08:00:00Z"), Source:"agent", Justification:"PRIORITY: stuck order"}]->(e16),
  (r1:RFQ {RFQNumber:"RFQ-C1"})-[:IS_RFQ_FOR_PO]->(c),
  (r2:RFQ {RFQNumber:"RFQ-C2"})-[:IS_RFQ_FOR_PO]->(c),
  (r1)-[:HAS_BUYER_RFQ_REJECTION {Date:datetime("2026-12-10T08:10:00Z"), Source:"simulation", Comment:"too dear"}]->(e20),
  (r2)-[:HAS_BUYER_RFQ_APPROVAL {Date:datetime("2026-12-10T08:20:00Z"), Source:"simulation"}]->(e20)
"""


def main():
    results = []

    def check(name, cond):
        results.append(bool(cond))
        print(f"{'PASS' if cond else 'FAIL'}  {name}")

    found = [t for t in seed_templates() if t["title"].startswith("PO and RFQ decision trace --")]
    check("the import script has the 'PO and RFQ decision trace' template, as a read", len(found) == 1 and found[0]["kind"] == "read")
    conn = relate.connect(":memory:")
    conn.execute(TOY)
    rows = [dict(r) for r in conn.execute(found[0]["cypher"], {"closedPOs": 10})]
    order = [r["PO"] for r in rows]
    check("each PO's decisions stay together, most recently closed PO first (A, then B, then C)",
          order == ["PO-A"] * 3 + ["PO-B"] * 3 + ["PO-C"] * 3)
    check("within a PO, oldest decision first",
          all(rows[i]["Date"] <= rows[i + 1]["Date"] for i in range(len(rows) - 1) if rows[i]["PO"] == rows[i + 1]["PO"]))
    c_rows = [r for r in rows if r["PO"] == "PO-C"]
    check("RFQ decisions are listed under their PO, with the RFQ number, including the rejected RFQ",
          [(r["Object"], r["ObjectNumber"], r["Decision"]) for r in c_rows] ==
          [("PO", "PO-C", "PO_CREATED_BY"), ("RFQ", "RFQ-C1", "HAS_BUYER_RFQ_REJECTION"), ("RFQ", "RFQ-C2", "HAS_BUYER_RFQ_APPROVAL")])
    check("the reason is the Justification on a creation and the Comment on a decision; source and employee are kept",
          c_rows[0]["Reason"] == "PRIORITY: stuck order" and c_rows[1]["Reason"] == "too dear"
          and c_rows[0]["Source"] == "agent" and c_rows[0]["By"] == "16")
    two = [dict(r) for r in conn.execute(found[0]["cypher"], {"closedPOs": 2})]
    check("$closedPOs limits the POs, not the rows: 2 gives PO-A and PO-B with all their decisions",
          sorted({r["PO"] for r in two}) == ["PO-A", "PO-B"] and len(two) == 6)

    print(f"\n{sum(results)}/{len(results)} checks passed")
    sys.exit(0 if all(results) else 1)


if __name__ == "__main__":
    main()
