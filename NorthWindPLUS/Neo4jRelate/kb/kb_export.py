"""Export the knowledge store as a Cypher script that rebuilds it anywhere Cypher runs.

Made for relate's browser playground (https://relatedb.ai/playground/): it runs relate in the page (WebAssembly)
on an in-memory database, and loads data by running Cypher, so pasting this script there gives a private copy of
the agent's knowledge graph to query and explore. Nothing is uploaded: the copy lives in that browser tab.

The script is plain openCypher, one statement per line, so it also loads into relate's CLI or Neo4j.
Embedding vectors are left out (large, and not useful to read).

    python kb/kb_export.py [store.rl] [out.cypher]
"""
from __future__ import annotations

import datetime as _dt
import json
import math
import re
import sys
from collections import defaultdict
from pathlib import Path

SKIP_PROPS = {"embedding"}
KEY = "_kid"            # temporary node key used to join relationships; removed at the end of the script
BATCH = 200
_NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def _name(s: str) -> str:
    return s if _NAME.match(s) else "`" + s.replace("`", "``") + "`"


def _lit(v):
    """A Cypher literal for a property value (None means: leave the property out)."""
    if v is None:
        return None
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return None if math.isnan(v) or math.isinf(v) else repr(v)
    if isinstance(v, str):
        return json.dumps(v)        # double-quoted, with \n, \", \\ and \uXXXX escapes: valid Cypher string syntax
    if isinstance(v, (list, tuple)):
        items = [_lit(x) for x in v]
        return "[" + ", ".join(i for i in items if i is not None) + "]"
    if isinstance(v, _dt.datetime):     # check before date: a datetime is also a date
        return f'{"datetime" if v.tzinfo else "localdatetime"}({json.dumps(v.isoformat())})'
    if isinstance(v, _dt.date):
        return f"date({json.dumps(v.isoformat())})"
    if isinstance(v, _dt.time):
        return f'{"time" if v.tzinfo else "localtime"}({json.dumps(v.isoformat())})'
    kind, text = getattr(v, "kind", None), getattr(v, "text", None)
    if kind and text:               # relate Temporal: date, datetime, localdatetime, time, localtime, duration
        fn = {"datetime": "datetime", "localdatetime": "localdatetime", "date": "date", "time": "time",
              "localtime": "localtime", "duration": "duration"}.get(kind)
        if fn:
            return f"{fn}({json.dumps(text)})"
    return json.dumps(str(v))


def _map(props: dict) -> str:
    parts = []
    for k, v in props.items():
        if k in SKIP_PROPS:
            continue
        lit = _lit(v)
        if lit is not None:
            parts.append(f"{_name(k)}: {lit}")
    return "{" + ", ".join(parts) + "}"


def playground_script(conn) -> tuple[str, dict]:
    """Return (script, counts) for every node and relationship in the store."""
    nodes = conn.execute("MATCH (n) RETURN elementId(n) AS id, labels(n) AS labels, properties(n) AS props")
    by_labels, ids = defaultdict(list), {}
    for r in nodes:
        ids[r["id"]] = len(ids)
        by_labels[tuple(sorted(r["labels"]))].append({KEY: ids[r["id"]], **r["props"]})

    rels = conn.execute("""MATCH (a)-[r]->(b)
                           RETURN elementId(a) AS a, type(r) AS t, properties(r) AS props, elementId(b) AS b""")
    by_type = defaultdict(list)
    for r in rels:
        by_type[r["t"]].append((ids[r["a"]], ids[r["b"]], r["props"]))

    out = ["// NorthWind PLUS knowledge store: the agent's memory, ontology and query templates.",
           "// Paste into https://relatedb.ai/playground/ and run (it builds a private copy in your browser tab).",
           f"// {len(ids)} nodes, {sum(len(v) for v in by_type.values())} relationships. Embeddings are left out.",
           "MATCH (n) DETACH DELETE n;"]
    for labels, rows in sorted(by_labels.items()):
        lab = "".join(":" + _name(l) for l in labels) or ":_Node"
        for i in range(0, len(rows), BATCH):
            out.append(f"UNWIND [{', '.join(_map(p) for p in rows[i:i + BATCH])}] AS p CREATE (n{lab}) SET n = p;")
    for t, rows in sorted(by_type.items()):
        for i in range(0, len(rows), BATCH):
            chunk = rows[i:i + BATCH]
            items = ", ".join(f"[{a}, {b}, {_map(p)}]" for a, b, p in chunk)
            out.append(f"UNWIND [{items}] AS r MATCH (a {{{KEY}: r[0]}}), (b {{{KEY}: r[1]}}) "
                       f"CREATE (a)-[x:{_name(t)}]->(b) SET x = r[2];")
    out.append(f"MATCH (n) REMOVE n.{KEY};")
    out.append("MATCH (n) RETURN labels(n)[0] AS label, count(*) AS nodes ORDER BY nodes DESC;")
    counts = {"nodes": len(ids), "relationships": sum(len(v) for v in by_type.values())}
    return "\n".join(out) + "\n", counts


def statements(script: str) -> list[str]:
    """Split a script written by playground_script (one statement per line, comments start with //)."""
    return [line.rstrip().rstrip(";") for line in script.splitlines()
            if line.strip() and not line.lstrip().startswith("//")]


# Example queries shown under the playground buttons, each with its own Copy button. Graph-shaped ones return paths
# (open the Graph tab); "(table)" ones return columns.
PLAYGROUND_QUERIES = [
    ("The agent's memory: recent questions and the templates and what-ifs they used or created",
     "MATCH (i:Interaction) WITH i ORDER BY i.startedAt DESC LIMIT 15\n"
     "MATCH p = (i)-[:USED|CREATED|RAN]->(x)\nOPTIONAL MATCH s = (x)-[:PART_OF]->(:WorkflowStep)\nRETURN p, s"),
    ("Templates the agent learned on its own, and the workflow steps they belong to",
     "MATCH (q:QueryTemplate {source: 'agent'})\nOPTIONAL MATCH p = (q)-[:PART_OF]->(:WorkflowStep)\nRETURN q, p"),
    ("Most reused templates (table)",
     "MATCH (q:QueryTemplate) WHERE q.useCount > 0\n"
     "RETURN q.name AS template, q.source AS source, q.governance AS governance, q.useCount AS uses\n"
     "ORDER BY uses DESC LIMIT 15"),
    ("What one template reads: the node types it uses and the relationships it traverses",
     "MATCH p = (q:QueryTemplate)-[:USES|TRAVERSES]->()\n"
     "WHERE q.title STARTS WITH 'PO and RFQ decision trace'\nRETURN p"),
    ("A workflow step: the relationships it involves and the node types they join",
     "MATCH p = (:WorkflowStep {name: 'Priority POs'})-[:INVOLVES]->(r:RelType)\n"
     "OPTIONAL MATCH s = (:NodeType)-[:SOURCE_OF]->(r)-[:TARGETS]->(:NodeType)\nRETURN p, s"),
    ("The ontology around purchase orders",
     "MATCH p = (:NodeType {name: 'PurchaseOrder'})-[:SOURCE_OF]->(:RelType)-[:TARGETS]->(:NodeType)\nRETURN p\n"
     "UNION\n"
     "MATCH p = (:NodeType)-[:SOURCE_OF]->(:RelType)-[:TARGETS]->(:NodeType {name: 'PurchaseOrder'})\nRETURN p"),
    ("Governed actions: what the agent may change, only with a role check and the user's confirmation (table)",
     "MATCH (q:QueryTemplate {governance: 'governed'})\nRETURN q.name AS action, q.description AS description"),
    ("The modelling principles the agent follows (table)",
     "MATCH (m:ModelPrinciple)\nRETURN m.rank AS rank, m.text AS principle ORDER BY rank"),
]


PLAYGROUND_URL = "https://relatedb.ai/playground/"

PLAYGROUND_STEPS = [
    "<b>Copy the script</b> with the button below.",
    "<b>Open the playground</b> with the button below (it opens in a new tab).",
    "On the playground's welcome screen, click <b>Load sample data</b>. There's no way around it; the script "
    "deletes the sample data first.",
    "In the editor, replace the <code>// preview entire graph ...</code> query with the script you copied: click in "
    "the editor, select all (Ctrl+A) and paste (Ctrl+V).",
    "Press <b>Ctrl+Enter</b> to run it.",
    "Allow a few seconds while relate loads the graph in your browser. The last result lists the nodes per label, "
    "and the sidebar shows the labels and relationship types.",
    "Select the pasted script in the editor and delete it.",
    "Ready to query! Copy one of the queries below, paste it into the editor and press Ctrl+Enter. In the Graph "
    "tab, double-click a node to expand it.",
]


def playground_panel(script: str) -> str:
    """HTML for the notebook: the steps, Copy and Open buttons, and example queries with their own Copy buttons."""
    import html as _html
    texts = [script] + [q for _, q in PLAYGROUND_QUERIES]
    js = json.dumps(texts).replace("</", "<\\/")      # keep "</" in the text from ending the <script> early
    btn = ("padding:6px 12px;border-radius:6px;border:0;background:#014063;color:#fff;cursor:pointer;"
           "font-size:13px;white-space:nowrap")
    steps = "".join(f"<li style='margin:3px 0'>{s}</li>" for s in PLAYGROUND_STEPS)
    rows = "".join(
        f"""<div style="margin:10px 0;padding:8px 10px;border:1px solid #c9d3da;border-radius:6px">
<div style="display:flex;justify-content:space-between;align-items:center;gap:10px">
<b style="font-size:13px">{i}. {_html.escape(title)}</b>
<button class="kbq" data-i="{i}" style="{btn}">Copy query</button></div>
<pre style="margin:6px 0 0;font-size:12px;white-space:pre-wrap">{_html.escape(q)}</pre></div>"""
        for i, (title, q) in enumerate(PLAYGROUND_QUERIES, 1))
    return f"""<div style="font-family:sans-serif;max-width:900px">
<ol style="padding-left:20px;font-size:14px">{steps}</ol>
<div style="display:flex;gap:12px;align-items:center;margin:10px 0">
<button class="kbq" data-i="0" style="{btn};font-size:14px;padding:8px 14px">Copy the script</button>
<a href="{PLAYGROUND_URL}" target="_blank" rel="noopener" style="padding:8px 14px;border-radius:6px;
background:#8fe3e8;color:#014063;text-decoration:none;font-size:14px">Open the playground</a>
<span id="kbmsg" style="font-size:13px"></span></div>
<div style="font-size:14px;margin-top:14px"><b>Queries to try</b></div>{rows}</div>
<script>
(() => {{
  const texts = {js};
  const msg = document.getElementById("kbmsg");
  document.querySelectorAll("button.kbq").forEach(b => b.onclick = () => {{
    const i = Number(b.dataset.i);
    navigator.clipboard.writeText(texts[i]).then(() => {{
      const old = b.textContent; b.textContent = "Copied"; setTimeout(() => b.textContent = old, 1500);
      if (i === 0) msg.textContent = "Script copied. Paste it into the playground's editor (steps 4 and 5).";
    }}, () => {{ msg.textContent = "The browser blocked copying here: use the file printed above instead."; }});
  }});
}})();
</script>"""


if __name__ == "__main__":
    import relate
    here = Path(__file__).resolve().parent
    store = Path(sys.argv[1]) if len(sys.argv) > 1 else here / "northwind_kb.rl"
    dest = Path(sys.argv[2]) if len(sys.argv) > 2 else here / "northwind_kb_playground.cypher"
    conn = relate.connect(str(store), read_only=True)
    text, counts = playground_script(conn)
    conn.close()
    dest.write_text(text, encoding="utf-8")
    print(f"Wrote {dest} ({len(text) / 1024:.0f} KB): {counts['nodes']} nodes, {counts['relationships']} relationships")
