import { createElement as h, useId } from "react";
import { defineComponent, reactive, useStateField } from "@openuidev/react-lang";
import { z } from "zod/v4";

// Small composable primitives. The program chooses the grouping, surrounding text,
// data and actions. None of these supply a heading, a container or example values.
export const progress = defineComponent({
  name: "Progress",
  description: "Horizontal progress. Optional segments for discrete stages, the next stage in blue. Only use known totals. Put labels in a separate Row.",
  props: z.object({ value: z.number(), total: z.number(), segmented: z.boolean().optional() }),
  component: ({ props: { value, total, segmented } }) => {
    if (!(total > 0) || !Number.isFinite(value)) return null;
    const n = Math.min(total, Math.max(0, value));
    const discrete = segmented && Number.isInteger(total) && total <= 32;
    return h("div", { className: "progress", role: "progressbar", "aria-label": "Progress",
      "aria-valuemin": 0, "aria-valuemax": total, "aria-valuenow": n },
      discrete ? Array.from({length: total}, (_, i) =>
        h("span", { key: i, className: i < n ? "done" : i === n ? "current" : "" }))
        : h("span", { className: "track" }, h("i", {style:{ width: (100 * n / total) + "%" }})));
  },
});

const mark = (checked, tone) => h("span", {
  className: "mark" + (checked ? " filled" : ""), "aria-hidden": true, "data-tone": tone
}, checked && h("svg", {width: "76%", height: "76%", viewBox:"0 0 16 16", fill:"none"},
  h("path", {d:"M3 8.4 6.4 11.7 13 4.6", stroke:"#142219", strokeWidth:"2", strokeLinecap:"round", strokeLinejoin:"round"})));

const copy = (title, detail, overline) => h("span", { className: "row-copy" },
  overline && h("small", null, overline), h("span", null, title), detail && h("small", null, detail));

export const checkRow = defineComponent({
  name: "CheckRow",
  description: "A tappable task. Bind a distinct boolean per row. Use detail for instructions, overline for a time or short label.",
  props: z.object({ checked: reactive(z.boolean()), title: z.string(), detail: z.string().optional(), overline: z.string().optional() }),
  component: function CheckRow({ props, statementId }) {
    const id = useId();
    const field = useStateField(statementId || id, props.checked);
    const done = field.value === true;
    return h("button", { className:"check-row", type:"button", role:"checkbox", "aria-checked": done,
      onClick: () => field.setValue(!done) },
      mark(done, "success"), copy(props.title, props.detail, props.overline));
  }
});

export const resultRow = defineComponent({
  name: "ResultRow",
  description: "Compact read-only label and trailing value. Optional supporting detail, semantic color and completion check. Use for comparisons, itemized results or feedback.",
  props: z.object({ title:z.string(), value:z.string(), detail:z.string().optional(),
    tone:z.enum(["ink","success","warning","danger","info","muted"]).optional(), completed:z.boolean().optional() }),
  component: ({ props }) => h("div", {className:"result-row"},
    props.completed && mark(true, "success"), copy(props.title, props.detail),
    h("span", { className: "result-value", "data-tone": props.tone }, props.value))
});
