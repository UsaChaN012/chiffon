// The chiffon cake in the header, drawn with plain WebGL. Its lens looks at the pointer.
// Draws only when something moves, stops off screen, and leaves the icon picture in place if WebGL is missing.
(() => {
  const box = document.querySelector(".cake"), cv = box.querySelector("canvas");
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const gl = cv.getContext("webgl", { alpha: true, antialias: true, premultipliedAlpha: true });
  if (!gl) return;
  const vs = `attribute vec3 p,n,c; attribute float k; uniform mat3 r; uniform float s; varying vec3 N,C,P,V; varying float K;
    void main(){ vec3 q=r*p; N=r*n; C=c; P=p; K=k; V=vec3(0.,0.,5.)-q; gl_Position=vec4(q.xy*s,-q.z*.2,1.-q.z*.17); }`;
  const fs = `precision mediump float; varying vec3 N,C,P,V; varying float K;
    float h(vec3 p){ return fract(sin(dot(p,vec3(12.9,78.2,37.7)))*43758.5); }
    float ns(vec3 p){ vec3 i=floor(p),f=fract(p); f=f*f*(3.-2.*f);
      return mix(mix(mix(h(i),h(i+vec3(1,0,0)),f.x),mix(h(i+vec3(0,1,0)),h(i+vec3(1,1,0)),f.x),f.y),
                 mix(mix(h(i+vec3(0,0,1)),h(i+vec3(1,0,1)),f.x),mix(h(i+vec3(0,1,1)),h(i+vec3(1,1,1)),f.x),f.y),f.z); }
    void main(){ vec3 n=normalize(N),v=normalize(V),l=normalize(vec3(-.45,.75,.8)); vec3 c=C;
      if(K<.5){ float a=ns(P*9.),b=ns(P*34.); c*=.9+.2*a; c=mix(c,c*vec3(.78,.62,.42),smoothstep(.72,.9,b)*.55); n=normalize(n+(b-.5)*.16);
        float d=max(dot(n,l)*.75+.25,0.); c*=.5+.62*d; c+=vec3(1.,.72,.6)*pow(1.-max(dot(n,v),0.),3.)*.22; }
      else { float d=length(P.xy)/.4; vec3 o=vec3(.169,.129,.251);
        c=d<.24?o:d<.5?vec3(.486,.42,.769):d<.78?vec3(.29,.231,.471):o; c*=.85+.3*max(dot(n,l),0.);
        vec3 hv=normalize(l+v); c+=pow(max(dot(n,hv),0.),70.)*.95; c+=vec3(.97,.66,.72)*pow(1.-max(dot(n,v),0.),2.5)*.5; }
      gl_FragColor=vec4(c,1.); }`;
  const prog = gl.createProgram();
  for (const [t, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) { const s = gl.createShader(t); gl.shaderSource(s, src); gl.compileShader(s); gl.attachShader(prog, s); }
  gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) return;
  gl.useProgram(prog);

  // Cross-section of the ring, from the hole over the top and down the outside: radius, height, ridge depth, colour.
  const hex = h => [h >> 16, h >> 8 & 255, h & 255].map(v => v / 255);
  const crust = hex(0xc97f30), gold = hex(0xf0b95a), crumb = hex(0xffdf9b);
  const prof = [[.40, -.62, 0, crust], [.40, .1, 0, crust], [.42, .24, 0, crust], [.47, .34, .1, gold], [.56, .4, .25, crumb], [.7, .43, .45, crumb], [.84, .41, .7, crumb],
                [.95, .35, .9, gold], [1.04, .24, 1, gold], [1.1, .08, 1, crust], [1.12, -.15, 1, crust], [1.09, -.45, 1, crust], [1.04, -.62, 1, crust], [.4, -.62, 0, crust]];
  const U = 280, verts = [], idx = [];
  const at = (i, j) => { const a = i / U * 2 * Math.PI, [r, z, f] = prof[j], R = r * (1 + .042 * f * Math.cos(14 * a)); return [R * Math.cos(a), R * Math.sin(a), z]; };
  const sub = (a, b) => a.map((v, i) => v - b[i]), cross = (a, b) => [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]];
  const unit = a => { const l = Math.hypot(...a) || 1; return a.map(v => v / l); };
  for (let j = 0; j < prof.length; j++) for (let i = 0; i <= U; i++) {
    const n = unit(cross(sub(at(i + 1, j), at(i - 1, j)), sub(at(i, Math.max(j - 1, 0)), at(i, Math.min(j + 1, prof.length - 1)))));
    verts.push(...at(i, j), ...n, ...prof[j][3], 0);
  }
  const grid = (o, rows, cols) => { for (let j = 0; j < rows; j++) for (let i = 0; i < cols; i++) { const a = o + j * (cols + 1) + i, b = a + cols + 1; idx.push(a, b, a + 1, a + 1, b, b + 1); } };
  grid(0, prof.length - 1, U);
  const base = verts.length / 10, T = 14, Q = 72;      // the lens: a shallow glass dome in the hole
  for (let j = 0; j <= T; j++) for (let i = 0; i <= Q; i++) {
    const a = i / Q * 2 * Math.PI, r = .4 * j / T, z = .3 - .75 * r * r, x = r * Math.cos(a), y = r * Math.sin(a);
    verts.push(x, y, z, ...unit([1.5 * x * 1.6, 1.5 * y * 1.6, 1]), 0, 0, 0, 1);
  }
  grid(base, T, Q);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(verts), gl.STATIC_DRAW);
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(idx), gl.STATIC_DRAW);
  [["p", 3, 0], ["n", 3, 12], ["c", 3, 24], ["k", 1, 36]].forEach(([a, s, o]) => { const l = gl.getAttribLocation(prog, a); gl.enableVertexAttribArray(l); gl.vertexAttribPointer(l, s, gl.FLOAT, false, 40, o); });
  gl.enable(gl.DEPTH_TEST);
  const ur = gl.getUniformLocation(prog, "r"), us = gl.getUniformLocation(prog, "s");

  const rest = { x: -.62, y: -.3 };
  let now = { ...rest }, aim = { ...rest }, spin = still.matches ? 0 : -1.5, seen = true, frame = 0;
  function paint() {
    const [cx, sx, cy, sy, cz, sz] = [Math.cos(now.x), Math.sin(now.x), Math.cos(now.y), Math.sin(now.y), Math.cos(spin), Math.sin(spin)];
    // Rx * Ry * Rz, column by column
    gl.uniformMatrix3fv(ur, false, [cy*cz, sx*sy*cz + cx*sz, -cx*sy*cz + sx*sz, -cy*sz, -sx*sy*sz + cx*cz, cx*sy*sz + sx*cz, sy, -sx*cy, cx*cy]);
    gl.uniform1f(us, .72);
    gl.viewport(0, 0, cv.width, cv.height); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.drawElements(gl.TRIANGLES, idx.length, gl.UNSIGNED_SHORT, 0);
  }
  function tick() {
    frame = 0;
    now.x += (aim.x - now.x) * .09; now.y += (aim.y - now.y) * .09; spin *= .955;
    if (Math.abs(spin) < .001) spin = 0;
    paint();
    if (spin || Math.abs(aim.x - now.x) + Math.abs(aim.y - now.y) > .002) wake();
  }
  const wake = () => { if (!frame && seen) frame = requestAnimationFrame(tick); };
  function size() {
    const d = Math.min(devicePixelRatio || 1, 2), w = Math.round(box.clientWidth * d);
    if (w && cv.width !== w) { cv.width = cv.height = w; paint(); }
  }
  addEventListener("pointermove", e => {
    if (still.matches || !seen || e.pointerType === "touch") return;
    const b = box.getBoundingClientRect(), f = v => Math.max(-1, Math.min(1, v));
    aim.y = f((e.clientX - b.left - b.width / 2) / innerWidth * 1.5) * .6;
    aim.x = f((e.clientY - b.top - b.height / 2) / innerHeight * 1.5) * .6;
    wake();
  }, { passive: true });
  document.documentElement.addEventListener("pointerleave", () => { aim = { ...rest }; wake(); });
  new IntersectionObserver(([e]) => { seen = e.isIntersecting; wake(); }).observe(box);
  new ResizeObserver(size).observe(box);
  cv.addEventListener("webglcontextlost", () => box.classList.remove("on"));
  size(); box.classList.add("on"); wake();
})();
