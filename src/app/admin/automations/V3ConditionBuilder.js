"use client";

const DEFAULT_LEAF = { field: "", op: "eq", value: "" };

function optionsFor(field, catalog) {
  // Module numbers are course positions; show them as students see them ("Module 2 – Part 1").
  if (["event_module", "current_module"].includes(field.key) && catalog.modules?.length) return catalog.modules.map((m) => ({ value: String(m.position), label: `${m.label}: ${m.title}` }));
  if (Array.isArray(field.options)) return field.options;
  if (field.options === "schools") return (catalog.schools || []).map((school) => ({ value: school.id, label: school.name }));
  if (field.options === "templates") return (catalog.templates || []).map((template) => ({ value: template.key, label: template.title }));
  return [];
}

function patchPath(tree, path, transform) {
  if (!path.length) return transform(tree);
  const [key, ...rest] = path;
  if (Array.isArray(tree)) return tree.map((item, index) => (index === key ? patchPath(item, rest, transform) : item));
  return { ...tree, [key]: patchPath(tree[key], rest, transform) };
}

function removeAt(tree, path) {
  const groupPath = path.slice(0, -2);
  const key = path.at(-2);
  const index = path.at(-1);
  const group = groupPath.reduce((node, part) => node[part], tree);
  const children = group[key].filter((_, childIndex) => childIndex !== index);
  if (children.length) return patchPath(tree, groupPath, () => ({ ...group, [key]: children }));
  if (!groupPath.length) return {};
  return removeAt(tree, groupPath);
}

function Group({ node, path, depth, onChange, catalog, operators, title }) {
  const groupKey = Object.hasOwn(node, "any") ? "any" : "all";
  const children = node[groupKey] || [];
  const update = (next) => onChange(patchPath(catalog.tree, path, () => next));

  return <fieldset className={`space-y-3 rounded-xl border border-border p-3 ${depth ? "ml-2" : ""}`}>
    <legend className="px-1 text-sm font-semibold">{title}{depth ? ` · level ${depth + 1}` : ""}</legend>
    <div className="flex flex-wrap items-center gap-2">
      <span className="text-sm">Match</span>
      <select className="input min-h-11 w-auto" aria-label={`${title} match type`} value={groupKey} onChange={(event) => update({ [event.target.value]: children })}>
        <option value="all">all conditions</option><option value="any">any condition</option>
      </select>
    </div>
    {children.map((child, index) => {
      const childPath = [...path, groupKey, index];
      if (child && (Array.isArray(child.all) || Array.isArray(child.any))) {
        return <Group key={index} node={child} path={childPath} depth={depth + 1} title="Nested group" catalog={catalog} operators={operators} onChange={onChange} />;
      }
      return <Leaf key={index} node={child} path={childPath} onChange={onChange} catalog={catalog} operators={operators} />;
    })}
    {children.length === 0 && <p className="text-sm text-muted">No conditions. An empty group does not filter people.</p>}
    <div className="flex flex-wrap gap-2">
      <button type="button" className="btn-secondary min-h-11" onClick={() => update({ [groupKey]: [...children, { ...DEFAULT_LEAF }] })}>Add condition</button>
      {depth < 2 && <button type="button" className="btn-secondary min-h-11" onClick={() => update({ [groupKey]: [...children, { all: [] }] })}>Add nested group</button>}
      {depth > 0 && <button type="button" className="btn-secondary min-h-11" onClick={() => onChange(removeAt(catalog.tree, path))}>Remove group</button>}
    </div>
  </fieldset>;
}

function Leaf({ node = DEFAULT_LEAF, path, onChange, catalog, operators }) {
  const field = catalog.fields.find((item) => item.key === node.field);
  const ops = field ? (operators[field.type] || []) : [];
  const options = field ? optionsFor(field, catalog) : [];
  const update = (next) => onChange(patchPath(catalog.tree, path, () => next));
  const setField = (key) => {
    const nextField = catalog.fields.find((item) => item.key === key);
    const nextOp = operators[nextField?.type]?.[0] || "eq";
    update({ field: key, op: nextOp, value: "", ...(nextField?.needs_module ? { module: "event" } : {}) });
  };
  const emptyOp = node.op === "empty" || node.op === "not_empty";
  const setValue = (value) => update({ ...node, value });

  return <div className="space-y-2 rounded-lg bg-surface-2 p-3">
    <div className="grid gap-2 sm:grid-cols-2">
      <label className="label">Field<select className="input" value={node.field || ""} onChange={(event) => setField(event.target.value)}>
        <option value="">Choose a field</option>{catalog.fields.map((item) => <option key={item.key} value={item.key}>{item.label}</option>)}
      </select></label>
      <label className="label">Rule<select className="input" disabled={!field} value={node.op || "eq"} onChange={(event) => update({ ...node, op: event.target.value, value: "" })}>
        {ops.map((op) => <option key={op} value={op}>{({ eq: "is", neq: "is not", gt: "is greater than", gte: "is at least", lt: "is less than", lte: "is at most", between: "is between", contains: "includes", not_contains: "does not include", empty: "is empty", not_empty: "is not empty" })[op] || op}</option>)}
      </select></label>
    </div>
    {field?.needs_module && <label className="label">Module<select className="input" value={node.module ?? "event"} onChange={(event) => update({ ...node, module: ["event", "current"].includes(event.target.value) ? event.target.value : Number(event.target.value) })}><option value="event">Same module as the event</option><option value="current">Current module (from the batch schedule)</option>{(catalog?.modules || []).map((m) => <option key={m.position} value={m.position}>{m.label}: {m.title}</option>)}</select></label>}
    {field?.key === "templates_sent" && <label className="label">Look back (days)<input className="input" type="number" min="1" max="365" value={node.days ?? 30} onChange={(event) => update({ ...node, days: Number(event.target.value) })} /></label>}
    {field && !emptyOp && <div className="grid gap-2 sm:grid-cols-2">
      {node.op === "between" ? <>
        {options.length ? <>
          <label className="label">From<select className="input" value={String(node.value?.[0] ?? "")} onChange={(event) => setValue([event.target.value, node.value?.[1] ?? ""])}><option value="">Choose</option>{options.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}</select></label>
          <label className="label">To<select className="input" value={String(node.value?.[1] ?? "")} onChange={(event) => setValue([node.value?.[0] ?? "", event.target.value])}><option value="">Choose</option>{options.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}</select></label>
        </> : <>
        <label className="label">From<input className="input" type="number" value={node.value?.[0] ?? ""} onChange={(event) => setValue([event.target.value, node.value?.[1] ?? ""])} /></label>
        <label className="label">To<input className="input" type="number" value={node.value?.[1] ?? ""} onChange={(event) => setValue([node.value?.[0] ?? "", event.target.value])} /></label>
        </>}
      </> : field.type === "bool" ? <label className="label">Value<select className="input" value={node.value === undefined ? "" : String(node.value)} onChange={(event) => setValue(event.target.value === "true")}><option value="">Choose</option><option value="true">Yes</option><option value="false">No</option></select></label>
        : options.length ? <label className="label">Value<select className="input" value={node.value ?? ""} onChange={(event) => setValue(event.target.value)}><option value="">Choose</option>{options.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}</select></label>
          : <label className="label">Value<input className="input" type={field.type === "number" ? "number" : "text"} value={node.value ?? ""} onChange={(event) => setValue(field.type === "number" ? event.target.value === "" ? "" : Number(event.target.value) : event.target.value)} /></label>}
    </div>}
    <button type="button" className="min-h-11 text-sm text-danger underline" onClick={() => onChange(removeAt(catalog.tree, path))}>Remove condition</button>
  </div>;
}

export default function V3ConditionBuilder({ value, onChange, catalog, title }) {
  const tree = value && (Array.isArray(value.all) || Array.isArray(value.any)) ? value : { all: [] };
  const operators = catalog.operators || {};
  const update = (next) => onChange(next);
  return <Group node={tree} path={[]} depth={0} title={title} catalog={{ ...catalog, tree }} operators={operators} onChange={update} />;
}
