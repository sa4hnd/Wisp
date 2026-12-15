import React from "react";
import { previewProgram } from "./stream.mjs";
import { createRoot } from "react-dom/client";
import { ThemeProvider } from "@openuidev/intelligent-ui-library";
import { Renderer } from "@openuidev/react-lang";
import { library } from "./library.mjs";

const host = document.getElementById("root");
const root = createRoot(host);
const post = (type, data = {}) => window.webkit.messageHandlers.prism.postMessage({type, ...data});
const font = '-apple-system, BlinkMacSystemFont, system-ui, sans-serif';
const theme = {
  intelligentFont: font, fontBody: font, intelligentCanvas: "#1d1d1d",
  intelligentInk: "#f8f8f8", intelligentMuted: "#b6b6b6", intelligentFaint: "#a1a1a1",
  intelligentSurface: "#1d1d1d", intelligentBorder: "#383838", intelligentBorderStrong: "#525252",
  intelligentSuccess: "#33bf68", intelligentWarning: "#fa9454", intelligentInfo: "#5ca6ff",
  intelligentDanger: "#ff7373", intelligentChart1: "#579cf9", intelligentChart2: "#38c283",
  intelligentRadiusXl: "16px", intelligentRadiusLg: "13px"
};

let lastHeight = 0;
let drawingReported = false;
let latestState = {};
let lastGood;
let pending;
let generation = 0;
const hasContent = () => host.textContent.trim() !== "" ||
  !!host.querySelector("svg, canvas, button, input, [role=progressbar]");
function measure() {
  if (!hasContent()) return;
  const value = Math.ceil(host.getBoundingClientRect().height);
  let drawing = 0;
  if (!drawingReported) {
    const figure = [...host.querySelectorAll("svg[viewBox]")].find(svg => svg.clientWidth > 80);
    if (figure) {
      drawing = figure.getBoundingClientRect().bottom - host.getBoundingClientRect().top;
      drawingReported = drawing > 0;
    }
  }
  // Reconfirm the final height even if a smaller partial measurement
  // was ignored by the phone while the drawing was streaming.
  if (value > 4 && (drawing > 0 || Math.abs(value - lastHeight) >= 1 || pending?.complete && !pending.measured)) {
    if (pending) pending.measured = true;
    lastHeight = value;
    post("height", {value, drawing});
  }
}
new ResizeObserver(measure).observe(host);

const onAction = ({type, params = {}, humanFriendlyMessage, formState, formName}) => {
  if (!navigator.userActivation.isActive) return;
  if (type === "CopyToClipboard") post("copy", {text: params.text});
  if (type === "open_url") post("link", {text: params.url});
  if (type === "continue_conversation") {
    const context = params.context ?? (formName ? formState : null);
    post("send", {text: humanFriendlyMessage + (context ? "\n" + JSON.stringify(context) : "")});
  }
};
function saveState(value) {
  latestState = value;
  post("state", {value});
}

class Boundary extends React.Component {
  state = {failed: false};
  static getDerivedStateFromError() { return {failed: true}; }
  componentDidCatch() { recover(this.props.version); }
  render() { return this.state.failed ? null : this.props.children; }
}

// Keep a single reconciled component tree through the stream. Only remount
// after a render exception, replaying the last working program and its state.
function recover(version) {
  if (version !== generation) return;
  generation++;
  if (lastGood && pending.source !== lastGood.source) {
    render(lastGood.source, pending.complete);
  } else if (pending.complete) {
    post("failed");
  }
}
function Commit({version}) {
  React.useLayoutEffect(() => {
    if (version !== generation) return;
    if (hasContent()) {
      lastGood = pending;
      measure();
    } else if (lastGood || pending.complete) {
      recover(version);
    }
  }, [version]);
  return null;
}
function render(source, complete) {
  pending = {source, complete};
  const version = generation;
  root.render(<Boundary key={generation} version={version}>
    <ThemeProvider mode="dark" darkTheme={theme}>
      <Renderer response={source} library={library} isStreaming={!complete}
        onAction={onAction} initialState={latestState} publishObservability={false}
        onStateUpdate={saveState} />
    </ThemeProvider>
    <Commit key={source.length + ":" + complete} version={version} />
  </Boundary>);
}

window.renderWisp = (source, complete, state, scale = 1) => {
  document.documentElement.style.fontSize = (17 * scale) + "px";
  if (!pending) latestState = state ?? {};
  // OpenUI assignments are line-oriented. Never let a half-written string,
  // conditional, or SVG path replace a usable earlier frame.
  const program = (complete ? source : previewProgram(source)).trim();
  if (!program) {
    if (complete) post("failed");
    return;
  }
  if (pending?.source === program && pending.complete === complete) return;
  render(program, complete);
};
