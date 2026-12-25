(() => {
  const LANG_KEY = "auralis-docs-lang";
  const SCHEME_KEY = "color-scheme";
  const root = document.documentElement;
  const metaScheme = document.querySelector('meta[name="color-scheme"]');
  const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // 1. Bilingual switcher (EN | TH)
  const langButtons = Array.from(document.querySelectorAll("[data-set-lang]"));

  function applyLang(lang, persist = false) {
    const normalized = lang === "th" ? "th" : "en";
    const fading = !reducedMotion && normalized !== root.lang;
    if (fading) document.body.classList.add("lang-fading");
    root.lang = normalized;
    for (const btn of langButtons) {
      btn.setAttribute("aria-pressed", String(btn.dataset.setLang === normalized));
    }
    if (persist) {
      try { localStorage.setItem(LANG_KEY, normalized); } catch {}
    }
    scheduleNavMeasure();
    if (fading) {
      requestAnimationFrame(() =>
        requestAnimationFrame(() => document.body.classList.remove("lang-fading"))
      );
    }
  }

  const urlLang = new URLSearchParams(location.search).get("lang");
  let initialLang = "en";
  if (urlLang === "th" || urlLang === "en") {
    initialLang = urlLang;
  } else {
    try {
      const saved = localStorage.getItem(LANG_KEY);
      if (saved === "th" || saved === "en") initialLang = saved;
    } catch {}
  }
  applyLang(initialLang, false);

  for (const btn of langButtons) {
    btn.addEventListener("click", () => applyLang(btn.dataset.setLang, true));
  }

  // 2. Two-state color scheme toggle (System default ↔ opposite override)
  const themeBtn = document.getElementById("theme-toggle");
  const mediaDark = matchMedia("(prefers-color-scheme: dark)");

  function currentRenderedScheme() {
    const content = metaScheme?.content || "light dark";
    if (content === "dark" || content === "light") return content;
    return mediaDark.matches ? "dark" : "light";
  }

  if (themeBtn && metaScheme) {
    themeBtn.addEventListener("click", () => {
      const systemScheme = mediaDark.matches ? "dark" : "light";
      const target = currentRenderedScheme() === "dark" ? "light" : "dark";
      if (target === systemScheme) {
        try { localStorage.removeItem(SCHEME_KEY); } catch {}
        metaScheme.content = "light dark";
      } else {
        try { localStorage.setItem(SCHEME_KEY, target); } catch {}
        metaScheme.content = target;
      }
    });
  }

  window.addEventListener("storage", (e) => {
    if (e.key === LANG_KEY && (e.newValue === "th" || e.newValue === "en")) {
      applyLang(e.newValue, false);
    }
    if (e.key === SCHEME_KEY && metaScheme) {
      metaScheme.content = (e.newValue === "light" || e.newValue === "dark") ? e.newValue : "light dark";
    }
  });

  // 3. Responsive navbar (inline when links fit, native popover when narrow)
  const header = document.querySelector(".site-header");
  const inner = header?.querySelector(".header-inner");
  const menu = document.getElementById("site-menu");
  let lastCollapsedWidth = 0;

  function measureNav() {
    if (!header || !inner || !menu) return;
    const wasOpen = menu.matches?.(":popover-open") ?? false;
    const wasWide = header.classList.contains("is-wide");
    if (!wasWide && header.clientWidth <= lastCollapsedWidth) return;

    header.classList.add("is-measuring", "is-wide");
    menu.removeAttribute("popover");
    const fits = inner.scrollWidth <= inner.clientWidth;

    if (fits) {
      lastCollapsedWidth = 0;
    } else {
      header.classList.remove("is-wide");
      menu.setAttribute("popover", "auto");
      lastCollapsedWidth = header.clientWidth;
      if (wasOpen && typeof menu.showPopover === "function") {
        try { menu.showPopover(); } catch {}
      }
    }
    requestAnimationFrame(() => header.classList.remove("is-measuring"));
  }

  let rafPending = false;
  function scheduleNavMeasure() {
    if (rafPending) return;
    rafPending = true;
    requestAnimationFrame(() => {
      rafPending = false;
      measureNav();
    });
  }

  if (header && menu && "ResizeObserver" in window) {
    const ro = new ResizeObserver(scheduleNavMeasure);
    ro.observe(header);
    ro.observe(menu);
  }
  measureNav();

  // Close mobile popover when clicking an anchor link
  menu?.addEventListener("click", (e) => {
    if (e.target.closest("a") && !header?.classList.contains("is-wide") && typeof menu.hidePopover === "function") {
      try { menu.hidePopover(); } catch {}
    }
  });

  // 4. Current section highlight (aria-current="page")
  const navLinks = Array.from(document.querySelectorAll('#site-menu a[href^="#"]'));
  const sectionMap = navLinks
    .map((a) => ({ link: a, el: document.querySelector(a.getAttribute("href")) }))
    .filter((item) => item.el);

  if ("IntersectionObserver" in window && sectionMap.length > 0) {
    const io = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((en) => en.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (!visible.length) return;
        const activeId = "#" + visible[0].target.id;
        for (const link of navLinks) {
          if (link.getAttribute("href") === activeId) {
            link.setAttribute("aria-current", "page");
          } else {
            link.removeAttribute("aria-current");
          }
        }
      },
      { rootMargin: "-20% 0px -65% 0px", threshold: 0 }
    );
    for (const item of sectionMap) io.observe(item.el);
  }

  // 5. One-click copy buttons on code blocks
  const liveStatus = document.getElementById("copy-status");
  for (const pre of document.querySelectorAll(".code-block pre")) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "copy-btn";
    btn.textContent = root.lang === "th" ? "คัดลอก" : "Copy";
    btn.addEventListener("click", async () => {
      const text = pre.textContent?.trim() ?? "";
      try {
        await navigator.clipboard.writeText(text);
        const isTH = root.lang === "th";
        btn.textContent = isTH ? "คัดลอกแล้ว" : "Copied";
        btn.classList.add("is-copied");
        if (liveStatus) liveStatus.textContent = isTH ? "คัดลอกคำสั่งแล้ว" : "Command copied to clipboard";
        setTimeout(() => {
          btn.textContent = root.lang === "th" ? "คัดลอก" : "Copy";
          btn.classList.remove("is-copied");
        }, 1600);
      } catch {
        btn.textContent = "Error";
      }
    });
    pre.parentElement?.appendChild(btn);
  }

  for (const btn of langButtons) {
    btn.addEventListener("click", () => {
      for (const copyBtn of document.querySelectorAll(".copy-btn")) {
        copyBtn.textContent = root.lang === "th" ? "คัดลอก" : "Copy";
        copyBtn.classList.remove("is-copied");
      }
    });
  }

  // 6. Scroll-reveal entrance (progressive enhancement: content is only ever
  //    hidden after JS confirms it can reveal it, and a safety timer unhides
  //    everything regardless; reduced-motion users get no hiding at all)
  if (!reducedMotion && "IntersectionObserver" in window) {
    const revealTargets = document.querySelectorAll(
      ".hero-shot, .section-header, .card, .callout, .table-wrapper"
    );
    if (revealTargets.length > 0) {
      const groups = new Map();
      revealTargets.forEach((el) => {
        el.classList.add("reveal");
        const key = el.parentElement;
        const idx = groups.get(key) ?? 0;
        groups.set(key, idx + 1);
        el.style.setProperty("--rd", Math.min(idx * 70, 280) + "ms");
      });
      document.body.classList.add("reveal-on");
      const revealIO = new IntersectionObserver(
        (entries) => {
          for (const entry of entries) {
            if (entry.isIntersecting) {
              entry.target.classList.add("is-in");
              revealIO.unobserve(entry.target);
            }
          }
        },
        { rootMargin: "0px 0px -8% 0px", threshold: 0.05 }
      );
      revealTargets.forEach((el) => revealIO.observe(el));
      setTimeout(() => {
        for (const el of revealTargets) el.classList.add("is-in");
      }, 4000);
    }
  }

  // 7. Click-to-zoom lightbox around the hero screenshot (native <dialog>)
  const shotOpen = document.getElementById("shot-open");
  const lightbox = document.getElementById("shot-lightbox");
  const shotClose = document.getElementById("shot-close");

  if (shotOpen && lightbox && typeof lightbox.showModal === "function") {
    shotOpen.addEventListener("click", () => {
      try { lightbox.showModal(); } catch {}
    });
    shotClose?.addEventListener("click", () => lightbox.close());
    lightbox.addEventListener("click", (e) => {
      if (e.target === lightbox) lightbox.close();
    });
  }

  // 8. Scroll progress hairline under sticky navbar
  const progressBar = document.getElementById("scroll-progress");
  if (progressBar) {
    let scrollRaf = false;
    const updateProgress = () => {
      scrollRaf = false;
      const maxScroll = Math.max(1, document.documentElement.scrollHeight - innerHeight);
      const p = Math.min(Math.max(scrollY / maxScroll, 0), 1);
      progressBar.style.setProperty("--scroll-p", p.toFixed(4));
    };
    window.addEventListener("scroll", () => {
      if (!scrollRaf) {
        scrollRaf = true;
        requestAnimationFrame(updateProgress);
      }
    }, { passive: true });
    updateProgress();
  }

  // 9. Subtle specular cursor glow on cards (fine pointer devices only)
  if (!reducedMotion && matchMedia("(hover: hover) and (pointer: fine)").matches) {
    for (const card of document.querySelectorAll(".card")) {
      card.addEventListener("pointermove", (e) => {
        const r = card.getBoundingClientRect();
        card.style.setProperty("--mx", `${(e.clientX - r.left).toFixed(0)}px`);
        card.style.setProperty("--my", `${(e.clientY - r.top).toFixed(0)}px`);
      }, { passive: true });
    }
  }

  // 10. Subtle live ambient spectrum canvas behind hero
  const specCanvas = document.getElementById("hero-spectrum");
  if (specCanvas && specCanvas.getContext) {
    const ctx = specCanvas.getContext("2d");
    const barCount = 52;
    let pointerNorm = 0.5;
    let heroVisible = true;
    let rafId = 0;

    if ("IntersectionObserver" in window) {
      const heroIO = new IntersectionObserver((entries) => {
        heroVisible = entries[0]?.isIntersecting ?? true;
        if (heroVisible && !reducedMotion && !rafId) draw(performance.now());
      });
      heroIO.observe(specCanvas);
    }

    specCanvas.parentElement?.addEventListener("pointermove", (e) => {
      const r = specCanvas.getBoundingClientRect();
      if (r.width > 0) pointerNorm = Math.min(Math.max((e.clientX - r.left) / r.width, 0), 1);
    }, { passive: true });

    const resizeCanvas = () => {
      const dpr = Math.min(devicePixelRatio || 1, 2);
      const w = specCanvas.clientWidth || 720;
      const h = specCanvas.clientHeight || 220;
      specCanvas.width = Math.round(w * dpr);
      specCanvas.height = Math.round(h * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    };
    resizeCanvas();
    window.addEventListener("resize", resizeCanvas, { passive: true });

    function draw(now) {
      rafId = 0;
      const w = specCanvas.clientWidth || 720;
      const h = specCanvas.clientHeight || 220;
      ctx.clearRect(0, 0, w, h);

      const isDark = metaScheme?.content === "dark" ||
        (metaScheme?.content !== "light" && matchMedia("(prefers-color-scheme: dark)").matches);
      const gap = 4;
      const barW = Math.max(2, (w - gap * (barCount - 1)) / barCount);
      const t = now * 0.0014;

      for (let i = 0; i < barCount; i++) {
        const u = i / (barCount - 1);
        const env = Math.sin(u * Math.PI);
        const focus = Math.exp(-Math.pow((u - pointerNorm) * 3.4, 2));
        const wave = 0.5 + 0.5 * Math.sin(t * (1.2 + (i % 5) * 0.17) + i * 0.55);
        const wave2 = 0.5 + 0.5 * Math.cos(t * 0.85 - i * 0.31);
        const amp = (0.14 + 0.42 * wave * wave2 + 0.24 * focus) * env;
        const barH = Math.max(6, amp * h * 0.72);
        const x = i * (barW + gap);
        const y = (h - barH) * 0.5;
        ctx.fillStyle = isDark
          ? `rgba(255, 64, 102, ${(0.08 + amp * 0.28).toFixed(3)})`
          : `rgba(225, 29, 72, ${(0.06 + amp * 0.22).toFixed(3)})`;
        ctx.beginPath();
        ctx.roundRect(x, y, barW, barH, barW * 0.5);
        ctx.fill();
      }

      if (!reducedMotion && heroVisible) {
        rafId = requestAnimationFrame(draw);
      }
    }

    draw(performance.now());
  }

  // 11. Interactive 5-Band RBJ Biquad PEQ Curve Toy
  const eqSvg = document.getElementById("eq-svg");
  if (eqSvg) {
    const svgNS = "http://www.w3.org/2000/svg";
    const eqGrid = document.getElementById("eq-grid");
    const eqFill = document.getElementById("eq-fill");
    const eqCurve = document.getElementById("eq-curve");
    const eqHandles = document.getElementById("eq-handles");
    const eqReadout = document.getElementById("eq-readout");
    const eqReset = document.getElementById("eq-reset");
    const presetButtons = Array.from(document.querySelectorAll(".eq-preset"));

    const plot = { x: 34, y: 16, w: 470, h: 174 };
    const minF = 20, maxF = 20000, minLog = Math.log10(minF), maxLog = Math.log10(maxF);
    const maxDB = 12;
    const fs = 48000;
    const bandFreqs = [60, 250, 1000, 4000, 12000];
    const bandLabels = ["60", "250", "1k", "4k", "12k"];
    const bandQ = 1.05;
    const presets = {
      flat: [0, 0, 0, 0, 0],
      bass: [6.0, 3.0, -0.5, 0.5, 1.0],
      vocal: [-1.5, 1.0, 4.5, 3.0, 0.5],
      warm: [3.5, 2.5, 0.0, -1.5, -3.0],
      air: [-0.5, 0.0, 0.5, 2.5, 5.5]
    };
    const gains = [...presets.flat];
    let activePreset = "flat";

    const fx = (f) => plot.x + ((Math.log10(f) - minLog) / (maxLog - minLog)) * plot.w;
    const dy = (db) => plot.y + ((maxDB - Math.max(-maxDB, Math.min(maxDB, db))) / (maxDB * 2)) * plot.h;

    const makeSvg = (tag, attrs = {}) => {
      const el = document.createElementNS(svgNS, tag);
      for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
      return el;
    };

    // Grid lines
    for (const db of [-12, -6, 0, 6, 12]) {
      const y = dy(db);
      eqGrid.appendChild(makeSvg("line", {
        x1: plot.x, y1: y, x2: plot.x + plot.w, y2: y,
        class: db === 0 ? "eq-grid-zero" : "eq-grid-line"
      }));
      const lbl = makeSvg("text", {
        x: plot.x - 6, y: y + 3.5, "text-anchor": "end", class: "eq-axis-label"
      });
      lbl.textContent = db > 0 ? `+${db}` : `${db}`;
      eqGrid.appendChild(lbl);
    }
    for (const [f, text] of [[30, "30"], [100, "100"], [300, "300"], [1000, "1k"], [3000, "3k"], [10000, "10k"]]) {
      const x = fx(f);
      eqGrid.appendChild(makeSvg("line", {
        x1: x, y1: plot.y, x2: x, y2: plot.y + plot.h, class: "eq-grid-line"
      }));
      const lbl = makeSvg("text", {
        x, y: plot.y + plot.h + 15, "text-anchor": "middle", class: "eq-axis-label"
      });
      lbl.textContent = text;
      eqGrid.appendChild(lbl);
    }

    function peakingDB(f, fc, gainDB, q) {
      if (Math.abs(gainDB) < 0.01) return 0;
      const A = Math.pow(10, gainDB / 40);
      const w0 = (2 * Math.PI * fc) / fs;
      const alpha = Math.sin(w0) / (2 * q);
      const cosw0 = Math.cos(w0);
      const b0 = 1 + alpha * A, b1 = -2 * cosw0, b2 = 1 - alpha * A;
      const a0 = 1 + alpha / A, a1 = -2 * cosw0, a2 = 1 - alpha / A;
      const w = (2 * Math.PI * f) / fs;
      const c1 = Math.cos(w), s1 = Math.sin(w), c2 = Math.cos(2 * w), s2 = Math.sin(2 * w);
      const numR = b0 + b1 * c1 + b2 * c2, numI = -(b1 * s1 + b2 * s2);
      const denR = a0 + a1 * c1 + a2 * c2, denI = -(a1 * s1 + a2 * s2);
      const mag2 = (numR * numR + numI * numI) / Math.max(1e-12, denR * denR + denI * denI);
      return 10 * Math.log10(Math.max(1e-12, mag2));
    }

    const handleGroups = bandFreqs.map((fc, i) => {
      const g = makeSvg("g", { class: "eq-handle", tabindex: "0", role: "slider", "aria-label": `${bandLabels[i]} Hz band`, "aria-valuemin": "-12", "aria-valuemax": "12", "aria-valuenow": "0" });
      const hit = makeSvg("circle", { r: 16, class: "eq-handle-hit" });
      const ring = makeSvg("circle", { r: 6.5, class: "eq-handle-ring" });
      const tag = makeSvg("text", { y: -12, "text-anchor": "middle", class: "eq-handle-label" });
      tag.textContent = bandLabels[i];
      g.append(hit, ring, tag);
      eqHandles.appendChild(g);

      let dragging = false;
      const setGainFromClientY = (clientY) => {
        const rect = eqSvg.getBoundingClientRect();
        const svgY = ((clientY - rect.top) / Math.max(1, rect.height)) * 220;
        const db = maxDB - ((svgY - plot.y) / plot.h) * (maxDB * 2);
        const clamped = Math.max(-maxDB, Math.min(maxDB, Math.round(db * 2) / 2));
        gains[i] = Math.abs(clamped) < 0.25 ? 0 : clamped;
        activePreset = "custom";
        renderEQ();
      };

      g.addEventListener("pointerdown", (e) => {
        e.preventDefault();
        dragging = true;
        g.classList.add("is-dragging");
        g.setPointerCapture?.(e.pointerId);
        setGainFromClientY(e.clientY);
      });
      g.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        setGainFromClientY(e.clientY);
      });
      const endDrag = () => {
        dragging = false;
        g.classList.remove("is-dragging");
      };
      g.addEventListener("pointerup", endDrag);
      g.addEventListener("pointercancel", endDrag);

      g.addEventListener("wheel", (e) => {
        e.preventDefault();
        const dir = (e.deltaY < 0 ? 1 : -1) * (e.altKey ? 0.25 : 0.5);
        gains[i] = Math.max(-maxDB, Math.min(maxDB, Math.round((gains[i] + dir) * 4) / 4));
        activePreset = "custom";
        renderEQ();
      }, { passive: false });

      g.addEventListener("keydown", (e) => {
        const step = e.altKey ? 0.25 : 0.5;
        if (e.key === "ArrowUp" || e.key === "ArrowRight") { e.preventDefault(); gains[i] = Math.min(maxDB, gains[i] + step); activePreset = "custom"; renderEQ(); }
        if (e.key === "ArrowDown" || e.key === "ArrowLeft") { e.preventDefault(); gains[i] = Math.max(-maxDB, gains[i] - step); activePreset = "custom"; renderEQ(); }
        if (e.key === "0") { gains[i] = 0; activePreset = "custom"; renderEQ(); }
      });

      g.addEventListener("dblclick", () => {
        gains[i] = 0;
        activePreset = "custom";
        renderEQ();
      });

      return g;
    });

    function renderEQ() {
      const steps = 110;
      let pathD = "";
      let peakDB = -99;
      for (let s = 0; s <= steps; s++) {
        const u = s / steps;
        const f = Math.pow(10, minLog + u * (maxLog - minLog));
        let sum = 0;
        for (let b = 0; b < bandFreqs.length; b++) {
          sum += peakingDB(f, bandFreqs[b], gains[b], bandQ);
        }
        if (sum > peakDB) peakDB = sum;
        const x = plot.x + u * plot.w;
        const y = dy(sum);
        pathD += `${s === 0 ? "M" : "L"}${x.toFixed(1)},${y.toFixed(1)}`;
      }
      const zeroY = dy(0);
      eqCurve.setAttribute("d", pathD);
      eqFill.setAttribute("d", `${pathD} L${(plot.x + plot.w).toFixed(1)},${zeroY.toFixed(1)} L${plot.x.toFixed(1)},${zeroY.toFixed(1)} Z`);

      handleGroups.forEach((g, i) => {
        const x = fx(bandFreqs[i]);
        const y = dy(gains[i]);
        g.setAttribute("transform", `translate(${x.toFixed(1)}, ${y.toFixed(1)})`);
        g.setAttribute("aria-valuenow", String(gains[i]));
        const lbl = g.querySelector(".eq-handle-label");
        if (lbl) lbl.setAttribute("y", gains[i] > 8 ? "20" : "-12");
      });

      presetButtons.forEach((btn) => {
        btn.classList.toggle("is-active", btn.dataset.preset === activePreset);
      });

      const presetLabel = activePreset === "custom"
        ? (root.lang === "th" ? "ปรับเอง" : "Custom")
        : activePreset.charAt(0).toUpperCase() + activePreset.slice(1);
      const peakStr = (peakDB > 0.05 ? "+" : "") + peakDB.toFixed(1) + " dB peak";
      if (eqReadout) eqReadout.textContent = `${presetLabel} · ${peakStr}`;
    }

    for (const btn of presetButtons) {
      btn.addEventListener("click", () => {
        const key = btn.dataset.preset;
        if (!presets[key]) return;
        presets[key].forEach((v, i) => { gains[i] = v; });
        activePreset = key;
        renderEQ();
      });
    }

    eqReset?.addEventListener("click", () => {
      gains.fill(0);
      activePreset = "flat";
      renderEQ();
    });

    for (const btn of langButtons) {
      btn.addEventListener("click", renderEQ);
    }

    renderEQ();
  }

  // 12. 3-Line Desktop Lyrics Live Preview (original demo lines, zero copyrighted lyrics)
  const lyricsPill = document.getElementById("lyrics-pill");
  const lyricOrig = document.getElementById("lyric-orig");
  const lyricRom = document.getElementById("lyric-rom");
  const lyricTr = document.getElementById("lyric-tr");
  const lyricFill = document.getElementById("lyrics-progress-fill");
  const lyricToggle = document.getElementById("lyrics-play-toggle");
  const lyricDots = Array.from(document.querySelectorAll(".lyric-dot"));

  if (lyricsPill && lyricOrig && lyricRom && lyricTr) {
    const demoLines = [
      {
        orig: "夜の風がそっと響く",
        rom: "Yoru no kaze ga sotto hibiku",
        tr: "สายลมยามค่ำคืนแว่วผ่านอย่างแผ่วเบา"
      },
      {
        orig: "静かな音に包まれて",
        rom: "Shizuka na oto ni tsutsumarete",
        tr: "โอบล้อมด้วยเสียงดนตรีอันเงียบสงบ"
      },
      {
        orig: "心まで澄みわたる夜",
        rom: "Kokoro made sumiwataru yoru",
        tr: "ค่ำคืนที่ทุกท่วงทำนองใสกระจ่างถึงหัวใจ"
      }
    ];
    let idx = 0;
    let playing = !reducedMotion;
    let elapsed = 0;
    let lastTs = performance.now();
    const durationMs = 3400;
    let inView = true;

    const updateToggleText = () => {
      if (!lyricToggle) return;
      lyricToggle.setAttribute("aria-pressed", String(playing));
      const enSpan = lyricToggle.querySelector('[data-lang="en"]');
      const thSpan = lyricToggle.querySelector('[data-lang="th"]');
      if (enSpan) enSpan.textContent = playing ? "Pause" : "Play";
      if (thSpan) thSpan.textContent = playing ? "หยุด" : "เล่น";
    };

    const showLine = (nextIdx) => {
      idx = (nextIdx + demoLines.length) % demoLines.length;
      elapsed = 0;
      lyricsPill.classList.add("is-swapping");
      setTimeout(() => {
        const line = demoLines[idx];
        lyricOrig.textContent = line.orig;
        lyricRom.textContent = line.rom;
        lyricTr.textContent = line.tr;
        lyricsPill.classList.remove("is-swapping");
      }, 150);
      lyricDots.forEach((d, i) => d.classList.toggle("is-active", i === idx));
      if (lyricFill) lyricFill.style.inlineSize = "0%";
    };

    if ("IntersectionObserver" in window) {
      const lio = new IntersectionObserver((entries) => {
        inView = entries[0]?.isIntersecting ?? true;
        if (inView) lastTs = performance.now();
      });
      lio.observe(lyricsPill);
    }

    lyricDots.forEach((dot) => {
      dot.addEventListener("click", () => {
        showLine(Number(dot.dataset.lyricIdx) || 0);
      });
    });

    lyricToggle?.addEventListener("click", () => {
      playing = !playing;
      lastTs = performance.now();
      updateToggleText();
    });

    updateToggleText();

    const tickLyrics = (now) => {
      if (playing && inView) {
        elapsed += Math.min(100, now - lastTs);
        if (lyricFill) lyricFill.style.inlineSize = `${Math.min(100, (elapsed / durationMs) * 100).toFixed(1)}%`;
        if (elapsed >= durationMs) {
          showLine(idx + 1);
        }
      }
      lastTs = now;
      if (!reducedMotion) requestAnimationFrame(tickLyrics);
    };
    if (!reducedMotion) requestAnimationFrame(tickLyrics);
  }
})();
