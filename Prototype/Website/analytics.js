// 官网统计与双栏演示分离。只有发布域名上的语言首页使用此脚本，原型和应用不引用它。
(() => {
  "use strict";

  const site = "https://twinly-mac.pages.dev";
  const ga = "G-DG3K5XZHPC";
  const pv = "zXT3tkdA";
  const languages = new Set(["zh-Hans", "en", "es", "ar", "hi", "ru", "fr", "pt"]);
  const lang = document.documentElement.lang;
  const path = lang === "zh-Hans" ? "/" : "/" + lang + "/";
  if (!languages.has(lang) || location.origin !== site || location.pathname !== path) return;

  // 不对携带任意查询内容或未知片段的分享链接启用第三方脚本。
  // 有效的推广参数仅限短标记，不能包含邮箱、路径或自由文本。
  const campaign = new Set(["utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term"]);
  const knownQuery = [...new URLSearchParams(location.search)].every(([key, value]) =>
    campaign.has(key) && /^[a-z0-9_-]{1,64}$/i.test(value)
  );
  const knownFragment = !location.hash || document.getElementById(location.hash.slice(1)) !== null;
  const storageKey = "twinly.web.analytics.v1";
  const panel = document.querySelector("#consent");
  const preferences = document.querySelector("#preferences");
  let active = false;

  // 在浏览器限制本地存储的情况下不预先同意。用户仍能对当前页作出选择。
  function choice() {
    try {
      return localStorage.getItem(storageKey);
    } catch {
      return null;
    }
  }

  function script(src, attributes = {}) {
    const tag = document.createElement("script");
    tag.src = src;
    tag.async = true;
    tag.referrerPolicy = "no-referrer";
    Object.assign(tag.dataset, attributes);
    document.head.append(tag);
  }

  function start() {
    if (active || !knownQuery || !knownFragment) return;
    active = true;
    // 两套队列均在同意后才创建。GA4 由 config 发送一次浏览，不为页内锚点再计 PV。
    window.dataLayer = window.dataLayer || [];
    window.gtag = function () { window.dataLayer.push(arguments); };
    window.gtag("consent", "default", {
      analytics_storage: "granted", ad_storage: "denied",
      ad_user_data: "denied", ad_personalization: "denied"
    });
    window.gtag("js", new Date());
    let referrer = "";
    try {
      referrer = new URL(document.referrer).origin;
    } catch {
      // 直接访问没有来源地址。不可解析的来源也留空。
    }
    window.gtag("config", ga, {
      allow_google_signals: false, allow_ad_personalization_signals: false,
      page_location: site + path, page_referrer: referrer, content_language: lang
    });
    script("https://www.googletagmanager.com/gtag/js?id=" + ga);

    // PVUV 自行上报页面浏览。禁用单页路由、下载和退出意图探测，始终使用无 Cookie 模式。
    window.pvuv = function () { (window.pvuv.q = window.pvuv.q || []).push(arguments); };
    script("https://www.pvuv.ai/f.js", {
      site: pv, api: "https://in.pvuv.ai", spa: "false", cookieless: "always",
      sensors: "off", downloads: "off", exitIntent: "off"
    });

    // 仅记录同意后实际进入视口的章节，每个章节每页最多一次。忽略初次加载时已错过的行为。
    if ("IntersectionObserver" in window) {
      const observer = new IntersectionObserver(entries => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          event(entry.target.id === "install" ? "install_view" : "permissions_view");
          observer.unobserve(entry.target);
        }
      });
      for (const heading of document.querySelectorAll("#permissions, #install")) observer.observe(heading);
    }
  }

  // 关闭 SDK 后刷新以卸载在此文档中运行的第三方脚本。不读取浏览器 Cookie 或自行创建用户标识。
  function stop() {
    if (!active) return;
    active = false;
    window["ga-disable-" + ga] = true;
    window.gtag("consent", "update", { analytics_storage: "denied" });
    window.pvuv("consent", "denied");
    location.reload();
  }

  // 用固定事件和有限枚举描述操作。既不序列化 DOM，也不传递输入、文件名、按键内容或整段链接。
  const actions = new Set([
    "theme_switch", "preview_open", "demo_copy", "demo_move", "demo_conflict",
    "demo_reset", "demo_launch", "source_click", "guide_click", "install_click",
    "permissions_view", "install_view", "build_open", "faq_open", "language_switch"
  ]);
  const topics = new Set(["privacy", "demo", "conflict", "trash", "templates", "finder", "language", "stats"]);
  function event(name, target = "") {
    if (!active || !actions.has(name)) return;
    const fields = { content_language: lang };
    if (name === "language_switch" && languages.has(target)) fields.target_language = target;
    if (name === "faq_open" && topics.has(target)) fields.faq_topic = target;
    window.gtag("event", name, fields);
    window.pvuv("event", name, fields);
  }
  document.addEventListener("twinly-action", e => event(e.detail));
  document.addEventListener("click", e => {
    const link = e.target.closest("a");
    if (link?.dataset.event) event(link.dataset.event);
    if (link?.hreflang && link.hreflang !== lang) event("language_switch", link.hreflang);
  });
  for (const item of document.querySelectorAll(".questions details, #build")) {
    item.addEventListener("toggle", () => {
      if (!item.open) return;
      if (item.id === "build") event("build_open");
      else event("faq_open", item.id.slice(4));
    });
  }

  // 初次访问把同意选项放在截图旁的正常文档流中，避免遮挡小屏上的功能。页脚可以随时重新选择。
  const initial = choice();
  preferences.hidden = false;
  if (initial === "yes") start();
  else if (initial !== "no") {
    document.querySelector(".caption").after(panel);
    panel.hidden = false;
  }
  preferences.addEventListener("click", () => {
    preferences.closest("footer").before(panel);
    panel.hidden = false;
    panel.querySelector("button").focus();
  });
  panel.querySelector("a").addEventListener("click", () => {
    document.querySelector("#faq-stats").open = true;
  });
  for (const button of panel.querySelectorAll("button")) {
    button.addEventListener("click", () => {
      const next = button.value;
      try {
        localStorage.setItem(storageKey, next);
      } catch {
        // 无法保存时只在当前文档内生效。
      }
      panel.hidden = true;
      if (next === "yes") start();
      else stop();
    });
  }
  // 在其他标签页撤回时也停止统计；从浏览器后退缓存恢复的页面同样重新核对。
  function refreshConsent() {
    if (choice() !== "yes") stop();
  }
  window.addEventListener("storage", e => {
    if (e.key === storageKey || e.key === null) refreshConsent();
  });
  window.addEventListener("pageshow", e => {
    if (e.persisted) refreshConsent();
  });
})();
