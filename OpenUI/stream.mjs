// The native host keeps the original stream. Only send a renderable prefix
// to the declarative parser. Never evaluate code or complete a partial shape.
export function previewProgram(source) {
  const start = source.lastIndexOf("\n") + 1;
  const line = source.slice(start).trimEnd();
  const prefix = source.slice(0, start);
  if (!line || (!line.endsWith(")") && !line.includes("Svg(") && !line.includes("G("))) return prefix;

  // Track nesting outside of quoted labels and path data. A long Svg can be
  // previewed as soon as a direct child closes, even inside a Card or Col.
  const stack = [];
  let quoted = false, shapeEnd = 0, suffix = "";
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (quoted && c === "\\") { i++; continue; }
    if (c === '"') { quoted = !quoted; continue; }
    if (quoted) continue;
    if (c === "(" || c === "[" || c === "{") {
      if (stack.length >= 64) return prefix;
      const drawing = c === "[" && line.slice(i - 4, i) === "Svg(";
      const group = c === "[" && line.slice(i - 2, i) === "G(";
      stack.push(drawing ? "svg" : group ? "group" : c === "[" ? "]" : c === "(" ? ")" : "}");
    } else if (c === ")" || c === "]" || c === "}") {
      const expected = stack.pop();
      if (expected !== c && !((expected === "svg" || expected === "group") && c === "]")) return prefix;
      if (c === ")" && (stack.at(-1) === "svg" || stack.at(-1) === "group")) {
        shapeEnd = i + 1;
        // Temporary bounds only until the model supplies its own viewBox.
        suffix = stack.slice().reverse().map(token =>
          token === "svg" ? '],"0 0 360 240"' : token === "group" ? "]" : token
        ).join("");
      }
    }
  }
  if (!quoted && !stack.length && line.endsWith(")")) return source;
  return shapeEnd ? prefix + line.slice(0, shapeEnd) + suffix : prefix;
}
