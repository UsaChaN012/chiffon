// Interactive parts of the page: the viewer you can try, and the JPG comparison.
(() => {
  const base = document.currentScript.src;      // the English page is one folder down
  const $ = id => document.getElementById(id);
  const T = (th, en) => document.documentElement.lang === "th" ? th : en;
  const pic = name => new URL(`img/${name}.jpg`, base).href;

  // Viewer. Keys work only while the window has focus, so they never fight with the page or a screen reader.
  const files = [["chiffon", T("ภาพวาดเค้กชิฟฟ่อนบนจาน", "Drawing of a chiffon cake on a plate")], ["dango", T("ภาพวาดดังโงะสามไม้", "Drawing of three sticks of dango")], ["kompeito", T("ภาพวาดลูกกวาดคมเปโต", "Drawing of kompeito candy")],
                 ["macaron", T("ภาพวาดมาการองวางซ้อนกัน", "Drawing of stacked macarons")], ["meringue", T("ภาพวาดเมอแรงก์บนถาด", "Drawing of meringues on a tray")], ["pudding", T("ภาพวาดพุดดิ้งราดคาราเมล", "Drawing of a pudding with caramel")]];
  const demo = $("demo"), img = $("d-img"), stage = img.parentElement;
  let n = 0, m = [1, 0, 0, 1], zoom = 1;
  const times = (a, b) => [a[0]*b[0] + a[2]*b[1], a[1]*b[0] + a[3]*b[1], a[0]*b[2] + a[2]*b[3], a[1]*b[2] + a[3]*b[3]];
  function draw() {
    const side = m[0] === 0, W = stage.clientWidth, H = stage.clientHeight;
    const w = Math.min(W, H * 4 / 3), h = w * 3 / 4, fit = side ? Math.min(W / h, H / w) : 1;
    img.style.transform = `matrix(${m.map(v => v * fit * zoom).join()},0,0)`;
    $("d-status").textContent = `${side ? "960 × 1280" : "1280 × 960"} | ${Math.round(fit * h / 960 * zoom * 100)}% | ${n + 1}/${files.length}`;
  }
  function show(i) {
    n = (i + files.length) % files.length; m = [1, 0, 0, 1]; zoom = 1;
    const t = img.style.transition; img.style.transition = "none";
    img.src = pic(files[n][0]); img.alt = files[n][1]; $("d-name").textContent = files[n][0] + ".jpg";
    draw(); img.offsetWidth; img.style.transition = t;
    new Image().src = pic(files[(n + 1) % files.length][0]);
  }
  const acts = {
    prev: () => show(n - 1), next: () => show(n + 1),
    r: () => { m = times([0, 1, -1, 0], m); draw(); }, l: () => { m = times([0, -1, 1, 0], m); draw(); },
    h: () => { m = times([-1, 0, 0, 1], m); draw(); }, v: () => { m = times([1, 0, 0, -1], m); draw(); },
    in: () => { zoom = Math.min(8, zoom * 1.25); draw(); }, out: () => { zoom = Math.max(.2, zoom / 1.25); draw(); },
    f: () => { zoom = 1; draw(); },
  };
  const codes = { ArrowLeft: "prev", ArrowRight: "next", KeyR: "r", KeyL: "l", KeyH: "h", KeyV: "v", KeyF: "f", Equal: "in", NumpadAdd: "in", Minus: "out", NumpadSubtract: "out" };
  demo.addEventListener("click", e => { const b = e.target.closest("[data-k]"); if (b) acts[b.dataset.k](); });
  demo.addEventListener("keydown", e => {
    const k = codes[e.code];
    if (!k || e.metaKey || e.ctrlKey || e.altKey) return;
    e.preventDefault(); acts[k]();
    const b = demo.querySelector(`[data-k=${k}]`);
    b.classList.add("hit"); setTimeout(() => b.classList.remove("hit"), 140);
  });
  new ResizeObserver(draw).observe(stage);

  // Comparison. The left picture really goes through a JPG encoder on every quarter turn.
  const W = 640, H = 480, left = $("c-lossy").getContext("2d", { willReadFrequently: true }), right = $("c-exact").getContext("2d");
  const run = $("c-run"), map = $("c-map"), make = (w, h) => Object.assign(document.createElement("canvas"), { width: w, height: h });
  let source, current, turns = 0;
  const jpg = c => new Promise((ok, no) => c.toBlob(b => b ? createImageBitmap(b).then(ok, no) : no(), "image/jpeg", .75));
  function quarter(p) {
    const c = make(p.height, p.width), x = c.getContext("2d");
    x.translate(p.height, 0); x.rotate(Math.PI / 2); x.drawImage(p, 0, 0);
    return c;
  }
  const pixels = p => { const x = make(W, H).getContext("2d"); x.drawImage(p, 0, 0); return x.getImageData(0, 0, W, H); };
  function render() {
    const a = source, b = pixels(current); let bad = 0;
    const d = new ImageData(W, H);
    for (let i = 0; i < a.data.length; i += 4) {
      let e = 0;
      for (let k = 0; k < 3; k++) { const q = Math.abs(a.data[i + k] - b.data[i + k]); e = Math.max(e, q); d.data[i + k] = Math.min(255, q * 10); }
      d.data[i + 3] = 255; if (e) bad++;
    }
    left.putImageData(map.checked ? d : b, 0, 0);
    if (map.checked) { right.fillStyle = "#000"; right.fillRect(0, 0, W, H); } else right.putImageData(a, 0, 0);
    const share = (bad / (W * H) * 100).toFixed(1);
    if (turns) $("c-lossy-t").textContent = T(`หมุนครบรอบ ${turns} ครั้ง จุดภาพเพี้ยนไป ${share}%`, `${turns} full turns, ${share}% of pixels changed`);
  }
  run.disabled = true;
  const first = new Image();
  first.onload = async () => {
    // Start from a decoded JPG at the size used here, so both sides begin equal.
    const c = make(W, H), x = c.getContext("2d"); x.imageSmoothingQuality = "high"; x.drawImage(first, 0, 0, W, H);
    current = await jpg(c); source = pixels(current); render(); run.disabled = false;
  };
  first.src = pic("kompeito");
  run.addEventListener("click", async () => {
    run.disabled = true;
    try { for (let i = 0; i < 10; i++) { for (let q = 0; q < 4; q++) current = await jpg(quarter(current)); turns++; render(); } }
    finally { run.disabled = false; }
  });
  map.addEventListener("change", () => source && render());
})();
