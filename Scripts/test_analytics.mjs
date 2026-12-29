// 用 node Scripts/test_analytics.mjs 离线执行。只检查本地队列和拟加载的标签，绝不请求第三方。
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { Script } from "node:vm";

const script = new Script(readFileSync(new URL("../Prototype/Website/analytics.js", import.meta.url), "utf8"));
const site = "https://twinly-mac.pages.dev";
const languages = ["zh-Hans", "en", "es", "ar", "hi", "ru", "fr", "pt"];
const guidePaths = ["guides/windows-to-mac/", "guides/dual-pane/"];
const storageKey = "twinly.web.analytics.v1";
const home = lang => lang === "zh-Hans" ? "/" : "/" + lang + "/";

function element(attributes = {}) {
  const listeners = new Map();
  return {
    hidden: true, ...attributes,
    addEventListener(type, fn) { listeners.set(type, [...(listeners.get(type) ?? []), fn]); },
    fire(type, data = {}) { for (const fn of listeners.get(type) ?? []) fn(data); }
  };
}

function visit(href = "/", { lang = "zh-Hans", choice = "yes", referrer = "", blocked = false } = {}) {
  const location = new URL(href, site);
  const article = location.pathname.includes("/guides/");
  const scripts = [];
  const win = element();
  const more = element();
  const yes = element({ value: "yes" });
  const no = element({ value: "no", focus() {} });
  const panel = element({
    querySelector: selector => selector === "a" ? more : no,
    querySelectorAll: () => [no, yes]
  });
  const settings = element({ closest: () => ({ before() {} }) });
  const topics = ["windows", "panes", "install", "access", "stats", "conflict", "sizes", "terminal", "updates"].map(topic => "faq-" + topic);
  const details = article ? [] : [...topics, "build"].map(id => element({ id, open: false }));
  const selectors = {
    "#consent": panel, "#preferences": settings, ".caption": { after() {} },
    "#faq-stats": details.find(item => item.id === "faq-stats")
  };
  const ids = article ? ["step-1", "step-2", "step-3", "conflicts", "compare", "rename", "move", "choice", "sizes", "terminal"] :
    ["demo", "install", "releases", "permissions", "shortcuts", ...topics];
  const document = element({
    referrer, documentElement: { lang },
    head: { append(tag) { scripts.push(tag); } },
    createElement(tag) { assert.equal(tag, "script"); return { dataset: {} }; },
    getElementById: id => ids.includes(id) ? { id } : null,
    querySelector: selector => selectors[selector] ?? null,
    querySelectorAll: selector => selector === ".questions details, #build" ? details : []
  });
  const localStorage = {
    getItem(key) { if (blocked) throw Error(); assert.equal(key, storageKey); return choice; },
    setItem(key, value) { if (blocked) throw Error(); assert.equal(key, storageKey); choice = value; }
  };
  let reloads = 0;
  location.reload = () => reloads++;
  script.runInNewContext({ document, location, window: win, localStorage, URL });
  const ga = type => Array.from(win.dataLayer ?? [], row => [...row]).filter(row => row[0] === type);
  const pv = () => Array.from(win.pvuv?.q ?? [], row => [...row]);
  const click = (event, hreflang = "", version = "") =>
    document.fire("click", { target: { closest: () => ({ dataset: { event, version }, hreflang }) } });
  return {
    scripts, win, settings, panel, more, yes, no, details, document, location, ga, pv, click,
    choice: () => choice, reloads: () => reloads,
    revokeElsewhere() { choice = "no"; win.fire("storage", { key: storageKey }); }
  };
}

function quiet(page) {
  assert.equal(page.scripts.length, 0);
  assert.equal(page.win.dataLayer, undefined);
  assert.equal(page.win.pvuv, undefined);
}

test("八语首页和指南均可识别无 Referer 的 ChatGPT 点击，不改地址且每页只统计一次", () => {
  for (const lang of languages) {
    for (const suffix of ["", ...guidePaths]) {
      const url = site + home(lang) + suffix;
      const anchor = suffix === guidePaths[0] ? "compare" : suffix ? "step-2" : "shortcuts";
      const href = url + "?utm_source=chatgpt.com#" + anchor;
      const page = visit(href, { lang, choice: null });
      assert.equal(page.panel.hidden, false);
      quiet(page);
      page.more.fire("click");
      if (!suffix) assert.equal(page.document.querySelector("#faq-stats").open, true);
      page.yes.fire("click");
      page.settings.fire("click");
      page.yes.fire("click");
      assert.equal(page.choice(), "yes");
      assert.equal(page.location.href, href);
      assert.equal(page.scripts.length, 2);
      const [ga, pv] = page.scripts;
      assert.match(ga.src, /^https:\/\/www\.googletagmanager\.com\/gtag\/js\?id=G-/);
      assert.equal(pv.src, "https://www.pvuv.ai/f.js");
      assert.equal(pv.dataset.cookieless, "always");
      assert.equal(pv.dataset.spa, "false");
      assert.ok(page.scripts.every(tag => tag.referrerPolicy === "no-referrer"));
      assert.deepEqual(Array.from(page.win.dataLayer, row => row[0]), ["consent", "set", "js"]);
      const consent = page.ga("consent")[0][2];
      assert.equal(consent.analytics_storage, "granted");
      for (const ad of ["ad_storage", "ad_user_data", "ad_personalization"]) assert.equal(consent[ad], "denied");
      const fields = page.ga("set")[0][1];
      assert.equal(fields.campaign_source, "chatgpt.com");
      assert.equal(fields.campaign_medium, "referral");
      assert.equal(fields.page_location, url);
      assert.equal(fields.page_referrer, "");
      assert.equal(fields.content_language, lang);
      assert.equal(fields.allow_google_signals, false);
      assert.equal(fields.allow_ad_personalization_signals, false);
      assert.equal(page.ga("event").length, 0);
      assert.equal(page.pv().length, 0);
    }
  }
});

test("已知来源保留明确媒介，普通短标记继续工作，GA4 不附加任意查询和来源路径", () => {
  for (const source of ["ChatGPT.com", "chat.openai.com", "claude.ai", "perplexity.ai", "gemini.google.com"]) {
    const page = visit("/?utm_source=" + source + "&utm_medium=organic&utm_term=private#install",
      { referrer: "https://chatgpt.com/c/private?next=private" });
    const fields = page.ga("set")[0][1];
    assert.equal(fields.campaign_source, source.toLowerCase());
    assert.equal(fields.campaign_medium, "organic");
    assert.equal(fields.page_referrer, "https://chatgpt.com");
    assert.doesNotMatch(JSON.stringify(page.win.dataLayer), /private|utm_|#install/);
  }
  const custom = visit("/?utm_source=chatgpt.com&utm_medium=untrusted");
  assert.doesNotMatch(JSON.stringify(custom.win.dataLayer), /untrusted/);
  const referred = visit("/", { referrer: "https://chatgpt.com/c/private?next=private" });
  assert.equal(referred.ga("set")[0][1].page_referrer, "https://chatgpt.com");
  assert.equal(referred.ga("set")[0][1].campaign_source, undefined);
  for (const href of ["/", "/?utm_source=manual&utm_campaign=post_12&utm_content=sample-a"]) {
    const page = visit(href);
    assert.equal(page.scripts.length, 2);
    const fields = page.ga("set")[0][1];
    assert.equal(fields.campaign_source, undefined);
    assert.equal(fields.campaign_medium, undefined);
    assert.equal(fields.page_location, site + "/");
  }
});

test("未批准的页面、语言、参数、重复键和未知片段都不加载第三方", () => {
  for (const href of [
    "https://twinly-app.pages.dev/", "https://example.org/", "https://user@test.invalid/",
    "https://user@twinly-mac.pages.dev/", "/demo/", "/en/", "/404.html",
    "/guides/other/", "/guides/dual-pane/extra/", "/#private", "/guides/dual-pane/#private",
    "/?utm_source=chatgpt.com&next=private", "/?utm_source=chatgpt.com&utm_source=other",
    "/?utm_source=chatgpt.com&%75tm_source=chatgpt.com", "/?utm_medium=chatgpt.com",
    "/?utm_source=chatgpt.com.invalid", "/?utm_source=example.org", "/?utm_source=user%40chatgpt.com",
    "/?utm_source=chatgpt.com%2Fprivate", "/?utm_source=https%3A%2F%2Fchatgpt.com",
    "/?utm_source=", "/?utm_term=two+words", "/?utm_campaign=" + "a".repeat(65)
  ]) {
    const page = visit(href);
    page.yes.fire("click");
    page.click("guide_click");
    quiet(page);
  }
  quiet(visit("/de/", { lang: "de" }));
  for (const lateURL of ["/#private", "/?unknown=1", "/demo/"]) {
    const page = visit("/", { choice: null });
    page.location.href = site + lateURL;
    page.yes.fire("click");
    quiet(page);
  }
});

test("指南可拒绝、重新同意、切换语言、点击站内外链接和撤回，停用后不再上报", () => {
  const page = visit("/fr/guides/dual-pane/?utm_source=chatgpt.com#conflicts", { lang: "fr", choice: null });
  page.no.fire("click");
  page.click("article_click");
  quiet(page);
  assert.equal(page.choice(), "no");
  page.settings.fire("click");
  assert.equal(page.panel.hidden, false);
  page.yes.fire("click");
  page.click(undefined, "pt");
  for (const action of ["article_click", "guide_click", "source_click", "install_click", "demo_launch", "unknown"]) {
    page.click(action);
  }
  const rows = page.ga("event");
  assert.deepEqual(rows.map(row => row[1]),
    ["language_switch", "article_click", "guide_click", "source_click", "install_click", "demo_launch"]);
  assert.equal(rows[0][2].target_language, "pt");
  assert.ok(rows.every(row => row[2].content_language === "fr"));
  assert.deepEqual(page.pv(), rows);
  page.settings.fire("click");
  page.no.fire("click");
  page.click("article_click");
  assert.equal(page.ga("event").length, rows.length);
  assert.equal(page.ga("consent").at(-1)[2].analytics_storage, "denied");
  assert.deepEqual(page.pv().at(-1), ["consent", "denied"]);
  assert.equal(page.reloads(), 1);
});

test("首页已知问答、安装命令、演示事件保持一致，跨标签撤回和存储被拒绝时仍可操作", () => {
  const page = visit();
  for (const item of page.details) {
    item.open = true;
    item.fire("toggle");
  }
  page.document.fire("twinly-action", { detail: "demo_copy" });
  page.document.fire("twinly-action", { detail: "arbitrary" });
  const rows = page.ga("event");
  assert.deepEqual(rows.filter(row => row[1] === "faq_open").map(row => row[2].faq_topic),
    ["windows", "panes", "install", "access", "stats", "conflict", "sizes", "terminal", "updates"]);
  assert.deepEqual(rows.slice(-2).map(row => row[1]), ["build_open", "demo_copy"]);
  assert.deepEqual(page.pv(), rows);
  page.revokeElsewhere();
  assert.equal(page.reloads(), 1);
  const blocked = visit("/", { blocked: true });
  quiet(blocked);
  blocked.yes.fire("click");
  assert.equal(blocked.scripts.length, 2);
  blocked.win.fire("pageshow", { persisted: true });
  assert.equal(blocked.reloads(), 1);
});

test("应用打开八语安装区、更新日志或问答不计为下载，版本摘要不加载统计", () => {
  quiet(visit("/latest.json"));
  for (const lang of languages) {
    for (const fragment of ["#install", "#releases", "#faq-updates"]) {
      const url = site + home(lang);
      const page = visit(url + fragment, { lang, choice: null });
      quiet(page);
      page.yes.fire("click");
      assert.equal(page.ga("set")[0][1].page_location, url);
      assert.equal(page.ga("event").length, 0);
      assert.equal(page.pv().length, 0);
    }
  }
});

test("下载只在同意后发送页面语言与合法版本号，撤回后停止", () => {
  const page = visit("/fr/", { lang: "fr", choice: "" });
  page.click("download_click", "", "0.3.0");
  quiet(page);
  page.yes.fire("click");
  for (const version of ["", "file.dmg", "1.2.3?path", "1.2", "0.3.0-beta", "123456.0.0"]) {
    page.click("download_click", "", version);
  }
  page.click("release_notes");
  page.click("download_click", "", "0.3.0");
  const rows = page.ga("event");
  assert.deepEqual(rows.map(row => row[1]), ["release_notes", "download_click"]);
  assert.deepEqual({ ...rows[1][2] }, { content_language: "fr", app_version: "0.3.0" });
  assert.deepEqual(page.pv(), rows);
  page.no.fire("click");
  page.click("download_click", "", "0.3.1");
  assert.equal(page.ga("event").length, rows.length);
});
