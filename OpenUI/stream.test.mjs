import test from "node:test";
import assert from "node:assert/strict";
import { previewProgram } from "./stream.mjs";

test("show only complete shapes while receiving a one-line figure", () => {
  const first = 'root = Col([Svg([Line(0,0,200,5)';
  const preview = first + '],"0 0 360 240")])';
  const rest = ',SvgText("a ) ] \\" b",120,50)';
  for (let i = 0; i < rest.length; ++i) {
    assert.equal(previewProgram(first + rest.slice(0,i)), preview);
  }
  const final = first + rest + '],"0 0 400 300","Diagram")])';
  assert.equal(previewProgram(final), final);
});

test("nested groups preserve the parent and the last finished shape", () => {
  const prefix = 'root = Col([figure])\n';
  const partial = 'figure = Svg([G([Circle(2,2,2),Path("M 1';
  assert.equal(previewProgram(prefix + partial),
    prefix + 'figure = Svg([G([Circle(2,2,2)])],"0 0 360 240")');
  assert.equal(previewProgram(prefix + 'layer = G([Rect(1,2,3,4),Line('),
    prefix + 'layer = G([Rect(1,2,3,4)])');
});

test("avoid truncating labels or inventing incomplete non-visual statements", () => {
  const prefix = 'root = Col([title])\n';
  assert.equal(previewProgram(prefix + 'title = Title("Svg([Rect(1,2,3,4)'), prefix);
  assert.equal(previewProgram(prefix + 'title = Title("Heading")'), prefix + 'title = Title("Heading")');
  assert.equal(previewProgram(prefix + '$value = 1'), prefix);
  assert.equal(previewProgram(prefix + 'title = Title("hello"'), prefix);
});
