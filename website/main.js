// Wisp site. No tracking, no network requests, no dependencies.
(() => {
  "use strict";

  document.documentElement.classList.add("js"); // also set inline in <head> to avoid a flash
  const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

  /* Navigation background after scrolling */
  const nav = document.querySelector("[data-nav]");
  if (nav) {
    const onScroll = () => nav.classList.toggle("is-scrolled", window.scrollY > 12);
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
  }

  /* Reveal on scroll */
  const revealed = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window && !reduceMotion.matches) {
    const io = new IntersectionObserver((entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        entry.target.classList.add("is-in");
        io.unobserve(entry.target);
      }
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    revealed.forEach((el) => {
      const siblings = Array.from(el.parentElement.children).filter((c) => c.classList.contains("reveal"));
      const index = siblings.indexOf(el);
      if (index > 0) el.style.setProperty("--d", `${Math.min(index, 6) * 70}ms`);
      io.observe(el);
    });
  } else {
    revealed.forEach((el) => el.classList.add("is-in"));
  }

  /* Pointer light on feature cards */
  document.querySelectorAll(".card").forEach((card) => {
    card.addEventListener("pointermove", (e) => {
      const r = card.getBoundingClientRect();
      card.style.setProperty("--mx", `${e.clientX - r.left}px`);
      card.style.setProperty("--my", `${e.clientY - r.top}px`);
    });
  });

  /* Copy buttons */
  document.querySelectorAll("[data-copy]").forEach((button) => {
    const source = document.querySelector(button.dataset.copy);
    if (!source) return;
    const label = button.textContent;
    button.addEventListener("click", async () => {
      const text = source.textContent.trim();
      let ok = false;
      try {
        await navigator.clipboard.writeText(text);
        ok = true;
      } catch {
        // Clipboard unavailable: select the commands so they can be copied by hand.
        const range = document.createRange();
        range.selectNodeContents(source);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
      }
      button.textContent = ok ? "Copied" : "Selected";
      button.dataset.state = ok ? "done" : "";
      setTimeout(() => {
        button.textContent = label;
        delete button.dataset.state;
      }, 1800);
    });
  });

  /* Aurora: a soft fluid light field drawn with WebGL, echoing the app's Metal effects. */
  const canvas = document.querySelector("[data-aurora]");
  if (!canvas) return;
  const gl = canvas.getContext("webgl", { alpha: true, antialias: false, premultipliedAlpha: true, powerPreference: "low-power" });
  if (!gl) return;

  const vertex = `
    attribute vec2 p;
    void main() { gl_Position = vec4(p, 0.0, 1.0); }
  `;
  const fragment = `
    precision mediump float;
    uniform vec2 res;
    uniform float t;

    float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
    float noise(vec2 p) {
      vec2 i = floor(p), f = fract(p);
      vec2 u = f * f * (3.0 - 2.0 * f);
      return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x),
                 mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
    }
    float fbm(vec2 p) {
      float v = 0.0, a = 0.5;
      for (int i = 0; i < 5; i++) { v += a * noise(p); p = p * 2.03 + vec2(1.7, 9.2); a *= 0.5; }
      return v;
    }

    void main() {
      vec2 uv = gl_FragCoord.xy / res;
      vec2 p = (gl_FragCoord.xy - 0.5 * res) / res.y;
      float s = t * 0.035;

      vec2 q = vec2(fbm(p * 1.4 + vec2(0.0, s)), fbm(p * 1.4 + vec2(5.2, -s)));
      vec2 r = vec2(fbm(p * 1.8 + 2.2 * q + vec2(1.7, 9.2) + s * 1.3),
                    fbm(p * 1.8 + 2.2 * q + vec2(8.3, 2.8) - s));
      float f = fbm(p * 1.6 + 2.6 * r);

      vec3 navy   = vec3(0.020, 0.024, 0.055);
      vec3 indigo = vec3(0.205, 0.160, 0.560);
      vec3 violet = vec3(0.560, 0.480, 1.000);
      vec3 blue   = vec3(0.250, 0.360, 0.900);

      vec3 col = mix(navy, indigo, smoothstep(0.25, 0.85, f));
      col = mix(col, blue, smoothstep(0.55, 1.0, r.x) * 0.35);
      col = mix(col, violet, pow(smoothstep(0.55, 1.05, f * (0.6 + q.y)), 2.0) * 0.8);

      // Ribbon of light across the upper half
      float band = exp(-pow((uv.y - 0.62 - 0.08 * sin(p.x * 2.2 + s * 6.0 + f * 3.0)) * 5.5, 2.0));
      col += violet * band * 0.22 * f;

      // Vignette into the page background
      float v = smoothstep(1.25, 0.15, length(vec2(p.x * 0.8, p.y + 0.1)));
      float a = clamp(v * (0.35 + f * 0.75), 0.0, 1.0) * 0.85;
      gl_FragColor = vec4(col * a, a);
    }
  `;

  const compile = (type, src) => {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, src);
    gl.compileShader(shader);
    return gl.getShaderParameter(shader, gl.COMPILE_STATUS) ? shader : null;
  };
  const vs = compile(gl.VERTEX_SHADER, vertex);
  const fs = compile(gl.FRAGMENT_SHADER, fragment);
  if (!vs || !fs) return;
  const program = gl.createProgram();
  gl.attachShader(program, vs);
  gl.attachShader(program, fs);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return;
  gl.useProgram(program);

  const buffer = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const loc = gl.getAttribLocation(program, "p");
  gl.enableVertexAttribArray(loc);
  gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
  const uRes = gl.getUniformLocation(program, "res");
  const uTime = gl.getUniformLocation(program, "t");

  // Render at reduced resolution; the field is soft, so this is invisible and cheap.
  const resize = () => {
    const scale = 0.5;
    const w = Math.max(1, Math.round(canvas.clientWidth * scale));
    const h = Math.max(1, Math.round(canvas.clientHeight * scale));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      gl.viewport(0, 0, w, h);
      gl.uniform2f(uRes, w, h);
    }
  };

  const start = performance.now() - 40000; // begin mid-flow rather than at a seam
  let visible = true;
  let frame = 0;
  let last = 0;

  const draw = (now) => {
    resize();
    gl.uniform1f(uTime, (now - start) / 1000);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };

  const loop = (now) => {
    frame = 0;
    if (!visible || document.hidden || reduceMotion.matches) return;
    if (now - last > 33) { // ~30 fps is plenty for slow light
      draw(now);
      last = now;
    }
    frame = requestAnimationFrame(loop);
  };

  const run = () => {
    if (frame) cancelAnimationFrame(frame);
    frame = 0;
    if (reduceMotion.matches) { draw(performance.now()); return; }
    if (visible && !document.hidden) frame = requestAnimationFrame(loop);
  };

  draw(performance.now());
  canvas.parentElement.classList.add("is-live");

  if ("IntersectionObserver" in window) {
    new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; run(); }).observe(canvas);
  }
  document.addEventListener("visibilitychange", run);
  reduceMotion.addEventListener?.("change", run);
  window.addEventListener("resize", () => { if (reduceMotion.matches || !frame) draw(performance.now()); }, { passive: true });
  canvas.addEventListener("webglcontextlost", (e) => { e.preventDefault(); canvas.parentElement.classList.remove("is-live"); });
  run();
})();
