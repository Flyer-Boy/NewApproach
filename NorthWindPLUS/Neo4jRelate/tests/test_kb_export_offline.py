"""Offline check: kb_export.playground_script rebuilds a store exactly (no Aura, no API key).

    python tests/test_kb_export_offline.py
"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE / "kb"))

import relate  # noqa: E402
from kb_export import PLAYGROUND_QUERIES, PLAYGROUND_STEPS, playground_panel, playground_script, statements  # noqa: E402

checks = []


def check(name, ok):
    checks.append(ok)
    print(("ok   " if ok else "FAIL ") + name)


def snapshot(conn):
    def norm(d):
        return {k: (v.text if hasattr(v, "text") else v) for k, v in d.items() if k != "embedding"}
    nodes = sorted((tuple(sorted(r["l"])), repr(sorted(norm(r["p"]).items())))
                   for r in conn.execute("MATCH (n) RETURN labels(n) AS l, properties(n) AS p"))
    rels = sorted((r["a"], r["t"], repr(sorted(r["p"].items())), r["b"])
                  for r in conn.execute("MATCH (a)-[x]->(b) RETURN a.name AS a, type(x) AS t, properties(x) AS p, "
                                        "b.name AS b"))
    return nodes, rels


src = relate.connect(":memory:")
src.execute("""CREATE (q:QueryTemplate {name: 'q1', title: 'Say "hi"; then\nstop', cypher: 'MATCH (n) RETURN n; // </script>',
                                       params: ['a', 'b'], useCount: 3, weight: 0.25, governed: true,
                                       createdAt: datetime('2026-12-14T11:03:42.70613297Z'), embedding: [0.1, 0.2]}),
                      (w:WorkflowStep {name: 'Priority POs', description: 'it\\'s `quoted` \\\\ here'}),
                      (k:KnowledgeBase {name: 'kb', builtOn: date('2026-12-14'), at: localdatetime('2026-12-14T08:00:00'),
                                       zoned: datetime('2026-12-14T08:00:00-03:00'), sources: ['model', 'semantics']}),
                      (m:A:B {name: 'two labels'}),
                      (q)-[:PART_OF {via: 'keyword'}]->(w),
                      (q)-[:PART_OF {via: 'relationship'}]->(w),
                      (m)-[:USES]->(q)""")
for i in range(450):        # more than one UNWIND batch
    src.execute("CREATE (:Property {name: $n, isKey: $k})", {"n": f"p{i}", "k": i % 2 == 0})
src.execute("MATCH (p:Property), (w:WorkflowStep) WHERE p.name IN ['p1', 'p300', 'p449'] CREATE (w)-[:HAS_PROPERTY]->(p)")

script, counts = playground_script(src)
check("counts", counts == {"nodes": 454, "relationships": 6})
check("embeddings left out", "embedding" not in script and "0.1, 0.2" not in script)
check("one statement per line", all(s.count("\n") == 0 for s in statements(script)))
check("starts by clearing the playground's sample data", statements(script)[0] == "MATCH (n) DETACH DELETE n")

dst = relate.connect(":memory:")
dst.execute("CREATE (:Sample {name: 'playground sample'})")
for s in statements(script):
    dst.execute(s)
a, b = snapshot(src), snapshot(dst)
check("nodes rebuilt exactly (labels, properties, dates, lists, quotes, newlines)", a[0] == b[0])
check("relationships rebuilt exactly (with properties)", a[1] == b[1])
check("temporary key removed", dst.execute("MATCH (n) WHERE n._kid IS NOT NULL RETURN count(n) AS c").single()["c"] == 0)
check("sample data cleared", dst.execute("MATCH (n:Sample) RETURN count(n) AS c").single()["c"] == 0)

ok = True
for title, q in PLAYGROUND_QUERIES:      # the example queries must at least run on a rebuilt store
    try:
        list(dst.execute(q))
    except Exception as e:  # noqa: BLE001
        ok = False
        print("   query failed:", title, e)
check(f"the {len(PLAYGROUND_QUERIES)} example queries run", ok)
panel = playground_panel(script)
check("panel: 8 steps, Copy and Open buttons, one Copy button per query",
      len(PLAYGROUND_STEPS) == 8 and "relatedb.ai/playground" in panel
      and panel.count('class="kbq"') == len(PLAYGROUND_QUERIES) + 1)
check("panel: no raw </script> inside the embedded text", panel.count("</script>") == 1)

print(f"\n{sum(checks)}/{len(checks)} checks passed")
sys.exit(0 if all(checks) else 1)
