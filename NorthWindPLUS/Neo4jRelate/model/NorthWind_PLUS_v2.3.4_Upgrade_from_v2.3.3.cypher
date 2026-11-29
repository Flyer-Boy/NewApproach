// -- NorthWind PLUS Graph Data Model: upgrade an existing v2.3.3 database to v2.3.4 (Neo4j Aura) --//
//
// Use this on a database that already has the v2.3.3 model (and possibly a running simulation) instead of
// re-running the full import script. Safe to run more than once: the statement uses MERGE.
//
// What v2.3.4 adds (see the header of NorthWind_PLUS_Graph_Data_Model_Import_v2.3.4.cypher for the full list):
//   1. The PriorityPoS state: a PO raised to free Customer Orders stuck in the fulfillment queue waits there for Level 3,
//      which approves it directly, whatever its cost.
//   2. In the GRAPH TYPE only: IS_PRIORITY_PO_STATE and PRIORITY_FOR (from the PO to each stuck Order it was raised for).
//   No existing data changes. Priority POs written by v2.3.3 (in NewPoS, with a "PRIORITY:" justification) stay where they
//   are and go through the normal L1/L2/L3 vetting.
//
// Steps -- in this order:
//   1. Stop the Python loops (Ctrl+C in each window), and stop the web UI and the agent.
//   2. Run the statement below, then the verification query.
//   3. Run NorthwindPlusGraphType_v2.3.4.cypher (it replaces the whole GRAPH TYPE).
//   4. Start the loops again with the v2.3.4 harness (run_loops_full.bat or run_loops_agents.bat, matching SIMULATION_MODE
//      in .env). The PO Vetting loop now approves priority POs at Level 3 before anything else.
//   5. Rebuild the agent's knowledge store: python kb/build_kb.py (the notebooks do this when the model files change).
//      What the agent learned is kept.

// 1. The new state collection, connected to the PoS superset.
MATCH (t:PoS {Name:"PoS"})
MERGE (pr:PriorityPoS {Name:"PriorityPoS"})
MERGE (t)-[:HAS_PRIORITY_PO_STATE]->(pr);

// Verification -- expect one row with PriorityPoS = 1 and the number of POs in each state.
MATCH (t:PoS {Name:"PoS"})
RETURN count{ (t)-[:HAS_PRIORITY_PO_STATE]->(:PriorityPoS) } AS PriorityPoS,
       count{ (:NewPoS)-[:IS_NEW_PO_STATE]->(:PurchaseOrder) } AS WaitingForApproval,
       count{ (:PriorityPoS)-[:IS_PRIORITY_PO_STATE]->(:PurchaseOrder) } AS WaitingForL3Priority;
