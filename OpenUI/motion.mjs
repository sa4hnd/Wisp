import { createElement as h, useEffect, useLayoutEffect, useRef, useState } from "react";
import { library } from "@openuidev/intelligent-ui-library";
import { defineComponent } from "@openuidev/react-lang";
import { z } from "zod/v4";

// Tracks contain data only. They never evaluate expressions as JavaScript.
// Flow uses an arc-length lookup table so complex paths cost nothing per frame.
export const flow = defineComponent({
  name: "Flow",
  description: "Motion track only. Draw moving streaks along SVG path d in viewBox coordinates. speed is units/sec (0 stops); count streaks; spread is full band width; length and width size each streak. Use separate paths before/after a constriction.",
  props: z.object({ d:z.string(), color:z.string(), speed:z.number(), count:z.number().optional(),
    spread:z.number().optional(), length:z.number().optional(), width:z.number().optional() }),
  component: () => null
});
export const animate = defineComponent({
  name: "Animate",
  description: "Motion track only. Animate a direct child of the Svg by its zero-based index, including a G group. Travel by x,y or rotate by degrees about x,y. One track per target. Duration in seconds.",
  props: z.object({ index:z.number(), kind:z.enum(["slide","oscillate","spin","swing"]),
    seconds:z.number(), x:z.number(), y:z.number(), degrees:z.number().optional() }),
  component: () => null
});

const limit = (x, lo, hi, fallback) => Number.isFinite(x) ? Math.min(hi, Math.max(lo, x)) : fallback;
const fraction = x => x - Math.floor(x);
function sample(d) {
  if (typeof d !== "string" || d.length > 1600 || !/^\s*[Mm][MmLlHhVvCcSsQqTtAaZz0-9eE.,+\s-]+$/.test(d)) return;
  const path = document.createElementNS("http://www.w3.org/2000/svg","path");
  path.setAttribute("d",d);
  try {
    const length = path.getTotalLength();
    if (!(length > 0.1 && length < 1e5)) return;
    const n = Math.ceil(limit(length / 3, 16, 160, 64));
    const points = Array.from({length:n+1}, (_,i) => path.getPointAtLength(i*length/n));
    return {length,n,points};
  } catch { return; }
}

function flowTrack(p, previous) {
  const curve = previous?.curve && p.d === previous.d ? previous.curve : sample(p.d);
  if (!curve) return;
  const speed = limit(p.speed,-1200,1200,0);
  const count = Math.round(limit(p.count,1,80,18));
  const spread = limit(p.spread,0,400,0);
  const tail = limit(p.length,0,60,7);
  const width = limit(p.width,0.35,18,1.25);
  const color = /^#(?:[0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(p.color) ? p.color : "#b5eeff";
  let phase = previous?.phase ?? 0;
  return { d:p.d, curve, moving:speed !== 0, get phase(){return phase;}, paint(ctx,dt) {
    phase = fraction(phase + dt * speed / curve.length);
    if (!speed) return;
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.beginPath();
    for (let i=0;i<count;i++) {
      const t = fraction(phase + (i+0.5)/count) * curve.n;
      const k = Math.floor(t);
      const a = curve.points[k], b = curve.points[k+1];
      const dx = b.x-a.x, dy = b.y-a.y;
      const inv = 1 / (Math.hypot(dx,dy) || 1);
      const offset = (fraction(i*0.61803398875+0.5)-0.5)*spread;
      const x = a.x + dx*(t-k) - dy*inv*offset;
      const y = a.y + dy*(t-k) + dx*inv*offset;
      const len = Math.max(0.01, tail*(0.65 + fraction(i*0.416)*0.65)) * Math.sign(speed);
      ctx.moveTo(x,y);
      ctx.lineTo(x-dx*inv*len,y-dy*inv*len);
    }
    ctx.stroke();
  }};
}

function transformTrack(svg,p,previous) {
  const node = svg.children[p.index];
  if (!node || !Number.isInteger(p.index)) return;
  const duration = limit(p.seconds,0.2,600,3);
  const x = limit(p.x,-10000,10000,0), y = limit(p.y,-10000,10000,0);
  const degrees = limit(p.degrees,-3600,3600,360);
  const rotate = p.kind === "spin" || p.kind === "swing";
  const repeat = p.kind === "slide" || p.kind === "spin";
  let phase = previous?.phase ?? 0;
  const original = node.getAttribute("transform");
  return {moving:true, get phase(){return phase;}, paint(_,dt) {
    phase = fraction(phase + dt/duration);
    const t = repeat ? phase : Math.sin(phase*Math.PI*2);
    const motion = rotate ? 'rotate('+degrees*t+' '+x+' '+y+')' : 'translate('+x*t+' '+y*t+')';
    node.setAttribute("transform", motion + (original ? ' '+original : ''));
  }, reset() {
    if (original === null) node.removeAttribute("transform");
    else node.setAttribute("transform",original);
  }};
}

function Scene({props,renderNode}) {
  const box = useRef(null), layer = useRef(null), tracks = useRef([]);
  const [paused,setPaused] = useState(() => matchMedia("(prefers-reduced-motion: reduce)").matches);
  const [ready,setReady] = useState(false);
  const [visible,setVisible] = useState(() => window.wispVisible !== false && !document.hidden);
  useEffect(() => {
    const update = () => setVisible(window.wispVisible !== false && !document.hidden);
    const motion = matchMedia("(prefers-reduced-motion: reduce)");
    const reduce = () => { if (motion.matches) setPaused(true); };
    window.addEventListener("wispvisibility",update);
    document.addEventListener("visibilitychange",update);
    motion.addEventListener("change",reduce);
    update();
    return () => {
      window.removeEventListener("wispvisibility",update);
      document.removeEventListener("visibilitychange",update);
      motion.removeEventListener("change",reduce);
    };
  },[]);
  useLayoutEffect(() => {
    const svg = box.current.querySelector("svg[viewBox]");
    const canvas = layer.current;
    const ctx = canvas.getContext("2d");
    if (!svg || !ctx) { setReady(false); return; }
    const previous = tracks.current;
    const next = (Array.isArray(props.tracks) ? props.tracks : []).slice(0,12).map((track,i)=>{
      if (!track?.props) return;
      if (track.typeName === "Flow") return flowTrack(track.props, previous[i]);
      if (track.typeName === "Animate") return transformTrack(svg,track.props,previous[i]);
    });
    tracks.current = next;
    const active = next.filter(Boolean);
    setReady(active.length > 0);
    let matrix;
    function paint(dt) {
      ctx.clearRect(0,0,canvas.width,canvas.height);
      ctx.save();
      if (matrix) {
        ctx.setTransform(matrix);
        ctx.lineCap="round";
        for (const track of active) track.paint(ctx,dt);
      }
      ctx.restore();
    }
    function resize(){
      const bounds = svg.getBoundingClientRect(), frame = box.current.getBoundingClientRect();
      const density = Math.min(2,devicePixelRatio||1);
      canvas.width = Math.min(2048,Math.round(bounds.width*density));
      canvas.height = Math.min(2048,Math.round(bounds.height*density));
      Object.assign(canvas.style, {left:bounds.left-frame.left+"px", top:bounds.top-frame.top+"px",
        width:bounds.width+"px",height:bounds.height+"px"});
      const v = svg.viewBox.baseVal;
      const scale = Math.min(canvas.width/v.width,canvas.height/v.height);
      matrix = Number.isFinite(scale) && scale > 0 ? new DOMMatrix([
        scale, 0, 0, scale, (canvas.width-v.width*scale)/2 - v.x*scale,
        (canvas.height-v.height*scale)/2 - v.y*scale
      ]) : null;
      paint(0);
    }
    resize();
    const observer = new ResizeObserver(resize);
    observer.observe(svg);
    let id, last;
    function frame(now) {
      const dt = last == null ? 0 : Math.min(0.05,(now-last)/1000);
      last = now;
      paint(dt);
      id = requestAnimationFrame(frame);
    }
    if (visible && !paused && active.some(track => track.moving)) id = requestAnimationFrame(frame);
    return () => {
      cancelAnimationFrame(id);
      observer.disconnect();
      for (const track of active) track.reset?.();
    };
  },[props.scene,props.tracks,paused,visible]);
  return h("div",{className:"motion"},
    h("div",{className:"motion-stage",ref:box}, renderNode(props.scene),
      h("canvas",{ref:layer,"aria-hidden":true})),
    ready && h("button",{className:"motion-toggle",type:"button",onClick:()=>setPaused(p=>!p)},
      h("svg",{"aria-hidden":true,viewBox:"0 0 20 20",width:18,height:18},
        h("circle",{cx:10,cy:10,r:8.5,fill:"none",stroke:"currentColor",strokeWidth:1.5}),
        h("path",{d:paused ? "M8 6 L14 10 L8 14Z" : "M7 6H9V14H7ZM11 6H13V14H11Z",fill:"currentColor"})),
      paused ? "Play simulation" : "Pause simulation"));

}

export const motion = defineComponent({
  name:"Motion",
  description:"A continuously animated SVG with built-in pause/play. Supply Svg and an array of Flow or Animate tracks. Slider expressions may change geometry and speed live.",
  props:z.object({scene:library.components.Svg.ref,tracks:z.array(z.union([flow.ref, animate.ref]))}),
  component:Scene
});
