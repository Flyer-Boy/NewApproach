# Design: Priority Purchase Orders (model v2.3.4)

Status: built and tested offline (`tests/test_priority_offline.py`, plus the stuck-orders and API suites); not yet run against Aura.

## Why

The stuck-orders feature (`DESIGN_stuck_orders.md`) raises a PO to free customer orders that have waited far longer
than usual. In v2.3.3 that PO lands in `NewPoS` like any other and waits its turn through L1, L2 and L3, then through
the supplier RFQ, the warehouse and finance: by the time it arrives, more orders are stuck. v2.3.3 could only mark it
with a `PRIORITY:` line in its justification. v2.3.4 makes priority part of the model.

## Decisions

| Question | Decision |
|---|---|
| Where does a priority PO wait for approval? | In a new state collection, `PriorityPoS`, under `PoS`: `(:PoS)-[:HAS_PRIORITY_PO_STATE]->(:PriorityPoS)-[:IS_PRIORITY_PO_STATE]->(:PurchaseOrder)`. State lives in relationships, so priority is a state, not a flag. |
| Who approves it? | Level 3, directly: no L1 or L2 step. In the simulation, L3 always approves a priority PO. |
| Whatever its cost? | Yes, even above the L3 limit (today such a PO has no approval path at all). The approval comment says it was a priority approval. |
| How does the graph know what it was for? | `(po)-[:PRIORITY_FOR {Date, Source}]->(order:Order)` for each stuck customer order it was raised to free. The agent and the Audit can answer "which orders did this PO free, and did it work?" |
| What happens after L3? | The normal journey (Buyer submits to the Supplier, Supplier RFQ, Buyer approval, Warehouse receipt, Finance closure), but a priority PO goes first in every queue, and its RFQ is never rejected. |
| How do the later loops know a PO is priority? | By the `PRIORITY_FOR` relationship. It stays after the PO leaves `PriorityPoS`, so no property flag is needed. |

## Model changes (v2.3.4)

- `PriorityPoS` collection node and `HAS_PRIORITY_PO_STATE` from `PoS`.
- `IS_PRIORITY_PO_STATE` (`Date`) from `PriorityPoS` to `PurchaseOrder`.
- `PRIORITY_FOR` (`Date`, `Source`) from `PurchaseOrder` to `Order`.
- Every query that counts the stock already on its way ("active" POs: new, approved, submitted) also counts
  priority POs, so restock recommendations, PO creation, resubmission and recent demand never order twice.
- Those counts start from the product: `OPTIONAL MATCH (p)<-[poi:HAS_PO_ITEM]-(po:PurchaseOrder) WHERE EXISTS { (po)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }`.
  The first version kept the v2.3.3 shape, `OPTIONAL MATCH ()-[:...four states...]->(:PurchaseOrder)-[poi:HAS_PO_ITEM]->(p)`,
  and on Aura the restock recommendation failed with a Neo4j planner internal error (`VerifyBestPlan`, GQL status 50N00):
  with four types the planner chose to scan every state relationship and join back, then failed its own plan check.
  Starting from the product avoids that plan, and is the cheaper one anyway. `tests/test_priority_offline.py` refuses the
  old shape.
- The governed template *Create a Purchase Order for stuck customer orders* writes into `PriorityPoS` and links the
  qualifying stuck orders with `PRIORITY_FOR`. Its checks are unchanged (role, `PRIORITY:` justification, source,
  stuck orders still open and still stuck, `CO-` prefix).
- A template for the new step, *L3 approves a priority PO*, beside the other vetting templates.
- Upgrade script `NorthWind_PLUS_v2.3.4_Upgrade_from_v2.3.3.cypher`: the collection, then the GRAPH TYPE.

## Simulation harness

- New PO Vetting action `l3_approve_priority`: an active Level3Approver approves the oldest PO in `PriorityPoS`,
  any cost, and moves it to `ApprovedPoS`.
- "First in every queue": an action can declare a priority eligibility query. When any action has priority work, the
  loop chooses among those actions only, and each action's own query picks a priority PO first. This covers
  `l3_approve_priority`, `buyer_submit_po`, `supplier_submit_rfq`, `rfq_approve`, `warehouse_delivery` and
  `finance_closure`.
- `rfq_reject` never matches an RFQ for a priority PO.

## Agent, UI and sandbox

- The stuck-orders flow is unchanged for the person: the PO they confirm now shows as waiting for L3.
- The Audit and the decisions template show priority POs and the orders each was raised for.
- The stuck-orders simulation pulls priority POs as stock on its way, like other active POs.

## An additive change, designed to roll out while the business runs

v2.3.4 changes the process (a new approval path, a new priority rule at every later step) but only adds to the data:

| | v2.3.4 |
|---|---|
| New nodes | 1 (the `PriorityPoS` collection) |
| New relationship types | 3 (`HAS_PRIORITY_PO_STATE`, `IS_PRIORITY_PO_STATE`, `PRIORITY_FOR`) |
| Existing nodes, relationships or properties changed | 0 |
| Data migrated | none: the upgrade script is one `MERGE` |
| Query code changed | 13 "stock on its way" lists gained one state; 5 later steps order priority first, and RFQ rejection skips priority POs; 1 new vetting action; the governed stuck-orders template |

Everything written under v2.3.3 stays valid: a priority PO raised before the upgrade sits in `NewPoS` and finishes its
normal L1/L2/L3 path. The agent picks the change up from the model files themselves (the GRAPH TYPE, the ontology and
the templates are rebuilt into its knowledge store), so no prompt changes.

The order of the rollout matters more than downtime:

1. Run the upgrade `MERGE` while the loops run: it only adds a node.
2. Apply the v2.3.4 GRAPH TYPE. Nothing existing changes, so current data stays valid. **Not yet tested under
   concurrent writes on Aura**: this is the step to confirm before calling it a live rollout.
3. Restart the PO Vetting loop with the v2.3.4 harness: from then on, priority POs have an approver.
4. Restart the other loops, in any order: until a priority PO exists, the new code behaves exactly like the old.
5. Deploy the agent and the web UI last, and rebuild the knowledge store: they are the only writers of priority POs.
   Deployed before step 3, a priority PO would wait in `PriorityPoS` with no one to approve it.

The upgrade script still tells you to stop the loops first, the safe default until step 2 has been tried live.

## Not in scope

- Reserving incoming priority stock for the stuck orders at fulfillment: the fulfillment rule is unchanged
  (oldest order that is fully in stock ships first). The optional reservation comparison already shows that trade-off.
- A priority path for POs that are not raised for stuck orders.
