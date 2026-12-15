import { motion, flow, animate } from "./motion.mjs";
import { progress, checkRow, resultRow } from "./inline.mjs";
import { library as intelligentUI } from "@openuidev/intelligent-ui-library";
import { defineAction } from "@openuidev/react-lang";
import { z } from "zod/v4";

// Adapted from thesysdev/open-intelligent-ui/src/lib/actions.ts.
// Only the iOS host handles external actions. No arbitrary pages or embeds.
const copy = defineAction({
  name: "CopyToClipboard",
  description: "Copy text to the clipboard, e.g. a shopping list built with @Join",
  params: z.object({ text: z.string() }),
});
export const library = intelligentUI.extend({
  components: { add: [progress, checkRow, resultRow, motion, flow, animate], remove: ["Flashcard", "HtmlView", "YouTube", "Image"] },
  actions: { add: [copy] },
});
