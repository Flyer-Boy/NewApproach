import { Fragment, useState } from "react";
import { Badge, Box, Button, Flex, HStack, NativeSelect, Spinner, Table, Text } from "@chakra-ui/react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { api, Trace } from "../api";

const SOURCES = ["simulation", "agent", "ui"];
const color = (s: string) => (s === "ui" ? "blue" : s === "agent" ? "purple" : "gray");
const when = (d: string | null) => d?.slice(0, 19).replace("T", " ") ?? "–";
// HAS_L2_PO_APPROVAL -> "L2 PO approval", PO_CREATED_BY -> "PO created by", HAS_BUYER_RFQ_REJECTION -> "Buyer RFQ rejection"
const decision = (t: string) => {
  const words = t.replace(/^HAS_/, "").split("_");
  return words.map((w, i) => (/^(PO|RFQ|L\d)$/.test(w) ? w : i === 0 ? w[0] + w.slice(1).toLowerCase() : w.toLowerCase())).join(" ");
};

function DecisionTrace() {
  const [closed, setClosed] = useState(10);
  const [open, setOpen] = useState<Set<string>>(new Set());
  const trace = useQuery({ queryKey: ["trace", closed], queryFn: () => api.trace(closed) });
  const toggle = (po: string) =>
    setOpen((cur) => { const next = new Set(cur); next.has(po) ? next.delete(po) : next.add(po); return next; });

  return (
    <Box mt={8}>
      <Flex justify="space-between" align="center" mb={1} gap={3} wrap="wrap">
        <Text fontWeight="semibold">Closed POs: decision trace</Text>
        <NativeSelect.Root size="sm" w="170px">
          <NativeSelect.Field value={closed} onChange={(e) => setClosed(Number(e.target.value))}>
            <option value={5}>last 5 closed POs</option>
            <option value={10}>last 10 closed POs</option>
            <option value={25}>last 25 closed POs</option>
          </NativeSelect.Field>
          <NativeSelect.Indicator />
        </NativeSelect.Root>
      </Flex>
      <Text color="fg.muted" fontSize="sm" mb={3}>
        Every decision on a PO and on its RFQs is a relationship to the person who made it, with when, through which
        channel and why. Click a PO to see its whole life, oldest decision first.
      </Text>
      {trace.isLoading && <Spinner />}
      {trace.error && <Text color="red.500">{(trace.error as Error).message}</Text>}
      {trace.data && <TraceTable data={trace.data} open={open} toggle={toggle} />}
    </Box>
  );
}

function TraceTable({ data, open, toggle }: { data: Trace; open: Set<string>; toggle: (po: string) => void }) {
  if (data.pos.length === 0) return <Text fontSize="sm">No closed POs yet.</Text>;
  return (
    <Table.Root size="sm" variant="line">
      <Table.Header>
        <Table.Row>
          <Table.ColumnHeader>PO / RFQ</Table.ColumnHeader>
          <Table.ColumnHeader>Decision</Table.ColumnHeader>
          <Table.ColumnHeader>Source</Table.ColumnHeader>
          <Table.ColumnHeader>By</Table.ColumnHeader>
          <Table.ColumnHeader>When</Table.ColumnHeader>
          <Table.ColumnHeader>Reason</Table.ColumnHeader>
        </Table.Row>
      </Table.Header>
      <Table.Body>
        {data.pos.map((po) => (
          <Fragment key={po.PONumber}>
            <Table.Row cursor="pointer" bg="bg.muted" onClick={() => toggle(po.PONumber)}>
              <Table.Cell fontWeight="semibold">{open.has(po.PONumber) ? "▾" : "▸"} {po.PONumber}</Table.Cell>
              <Table.Cell>
                {po.steps.length} {po.steps.length === 1 ? "decision" : "decisions"}
                {po.Rejections > 0 && <Badge colorPalette="orange" ms={2}>{po.Rejections} rejected</Badge>}
              </Table.Cell>
              <Table.Cell>
                <HStack gap={1}>{po.Sources.map((s) => <Badge key={s} colorPalette={color(s)}>{s}</Badge>)}</HStack>
              </Table.Cell>
              <Table.Cell />
              <Table.Cell fontSize="xs">closed {when(po.Closed)}</Table.Cell>
              <Table.Cell />
            </Table.Row>
            {open.has(po.PONumber) && po.steps.map((st, i) => (
              <Table.Row key={`${po.PONumber}-${i}`}>
                <Table.Cell ps={8} fontSize="xs">
                  <Badge variant="outline" me={2}>{st.Object}</Badge>{st.Object === "RFQ" ? st.ObjectNumber : ""}
                </Table.Cell>
                <Table.Cell fontSize="xs" color={st.Decision.endsWith("_REJECTION") ? "orange.600" : undefined}>
                  {decision(st.Decision)}
                </Table.Cell>
                <Table.Cell>{st.Source && <Badge colorPalette={color(st.Source)}>{st.Source}</Badge>}</Table.Cell>
                <Table.Cell fontSize="xs">{st.Name ?? `Employee ${st.By}`}</Table.Cell>
                <Table.Cell fontSize="xs">{when(st.Date)}</Table.Cell>
                <Table.Cell fontSize="xs" maxW="360px">{st.Reason ?? "–"}</Table.Cell>
              </Table.Row>
            ))}
          </Fragment>
        ))}
      </Table.Body>
    </Table.Root>
  );
}

export default function AuditScreen() {
  const qc = useQueryClient();
  const [hours, setHours] = useState(24);
  const [source, setSource] = useState("all");
  const audit = useQuery({ queryKey: ["audit", hours], queryFn: () => api.audit(hours) });

  if (audit.isLoading) return <Spinner mt={6} />;
  if (audit.error) return <Text color="red.500" mt={4}>{(audit.error as Error).message}</Text>;
  const a = audit.data!;
  const count = (s: string, act: string) => a.activity.find((r) => r.Source === s && r.Action === act)?.POs ?? 0;
  const decisions = a.decisions.filter((d) => source === "all" || d.Source === source);

  return (
    <Box pt={4}>
      <Flex justify="space-between" align="center" mb={3} gap={3} wrap="wrap">
        <Text color="fg.muted" fontSize="sm">Three front ends, one graph: who created, resubmitted and cancelled POs, and why.</Text>
        <HStack>
          <NativeSelect.Root size="sm" w="150px">
            <NativeSelect.Field value={hours} onChange={(e) => setHours(Number(e.target.value))}>
              <option value={1}>last hour</option>
              <option value={24}>last 24 hours</option>
              <option value={168}>last 7 days</option>
            </NativeSelect.Field>
            <NativeSelect.Indicator />
          </NativeSelect.Root>
          <Button size="sm" variant="outline" onClick={() => qc.invalidateQueries({ queryKey: ["audit"] })}>Reload</Button>
        </HStack>
      </Flex>

      <Table.Root size="sm" variant="outline" mb={6} maxW="560px">
        <Table.Header>
          <Table.Row>
            <Table.ColumnHeader>Source</Table.ColumnHeader>
            <Table.ColumnHeader textAlign="end">Created</Table.ColumnHeader>
            <Table.ColumnHeader textAlign="end">Resubmitted</Table.ColumnHeader>
            <Table.ColumnHeader textAlign="end">Cancelled</Table.ColumnHeader>
          </Table.Row>
        </Table.Header>
        <Table.Body>
          {SOURCES.map((s) => (
            <Table.Row key={s}>
              <Table.Cell><Badge colorPalette={color(s)}>{s}</Badge></Table.Cell>
              <Table.Cell textAlign="end">{count(s, "created")}</Table.Cell>
              <Table.Cell textAlign="end">{count(s, "resubmitted")}</Table.Cell>
              <Table.Cell textAlign="end">{count(s, "cancelled")}</Table.Cell>
            </Table.Row>
          ))}
        </Table.Body>
      </Table.Root>

      <Flex justify="space-between" align="center" mb={2}>
        <Text fontWeight="semibold">Decisions by people (agent and UI)</Text>
        <NativeSelect.Root size="sm" w="150px">
          <NativeSelect.Field value={source} onChange={(e) => setSource(e.target.value)}>
            <option value="all">agent and UI</option>
            <option value="agent">agent only</option>
            <option value="ui">UI only</option>
          </NativeSelect.Field>
          <NativeSelect.Indicator />
        </NativeSelect.Root>
      </Flex>
      <Table.Root size="sm" variant="line">
        <Table.Header>
          <Table.Row>
            <Table.ColumnHeader>PO</Table.ColumnHeader>
            <Table.ColumnHeader>Action</Table.ColumnHeader>
            <Table.ColumnHeader>Source</Table.ColumnHeader>
            <Table.ColumnHeader>By</Table.ColumnHeader>
            <Table.ColumnHeader>When</Table.ColumnHeader>
            <Table.ColumnHeader>Justification</Table.ColumnHeader>
            <Table.ColumnHeader>Changed vs recommendation</Table.ColumnHeader>
          </Table.Row>
        </Table.Header>
        <Table.Body>
          {decisions.map((d) => (
            <Table.Row key={d.PONumber + d.Action}>
              <Table.Cell>{d.PONumber}{d.ResubmittedFrom ? ` (from ${d.ResubmittedFrom})` : ""}</Table.Cell>
              <Table.Cell>
                {d.Action}
                {d.PriorityFor && d.PriorityFor.length > 0 && (
                  <Badge colorPalette="red" ms={2} title={`Priority PO for ${d.PriorityFor.join(", ")}`}>priority: {d.PriorityFor.join(", ")}</Badge>
                )}
              </Table.Cell>
              <Table.Cell><Badge colorPalette={color(d.Source)}>{d.Source}</Badge></Table.Cell>
              <Table.Cell>{d.By}</Table.Cell>
              <Table.Cell fontSize="xs">{d.Date?.slice(0, 19).replace("T", " ")}</Table.Cell>
              <Table.Cell fontSize="xs" maxW="320px">{d.Justification}</Table.Cell>
              <Table.Cell fontSize="xs">
                {d.ChangedLines.map((l) => `${l.Product}: ${l.Ordered} vs ${l.Recommended ?? "not recommended"}`).join(" · ") || "–"}
              </Table.Cell>
            </Table.Row>
          ))}
          {decisions.length === 0 && (
            <Table.Row><Table.Cell colSpan={7}>No decisions yet.</Table.Cell></Table.Row>
          )}
        </Table.Body>
      </Table.Root>

      <DecisionTrace />
    </Box>
  );
}
