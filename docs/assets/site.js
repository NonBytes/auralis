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
})();
