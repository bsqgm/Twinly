#!/usr/bin/env python3
"""在内存中验证官网，既不访问外部服务，也不需要真实站长验证值。"""

from fnmatch import fnmatchcase
from io import BytesIO
import json
import subprocess
from dataclasses import asdict
from unittest.mock import patch
import re
import unittest
import xml.etree.ElementTree as ET
import zipfile
from html import unescape
from html.parser import HTMLParser
from urllib.parse import urldefrag, urljoin, urlparse
from urllib.robotparser import RobotFileParser

import releases
import build_pages
import build_website as web


class Page(HTMLParser):
    """收集已解码的标签与属性，避免以属性顺序判定 SEO 是否正确。"""

    def __init__(self, html):
        super().__init__()
        self.elements = []
        self.feed(html)
        self.close()

    def handle_starttag(self, tag, attrs):
        self.elements.append((tag, dict(attrs)))

    def all(self, tag, **attrs):
        return [el for name, el in self.elements
                if name == tag and all(el.get(k) == v for k, v in attrs.items())]

    def one(self, tag, **attrs):
        # 缺少元素或重复声明都属于构建错误。
        result, = self.all(tag, **attrs)
        return result


class WebsiteTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.words = web.translations()
        cls.files = web.site_files(cls.words, "public-test-placeholder")
        cls.pages = {lang: cls.files[path.lstrip("/") + "index.html"].decode()
                     for lang, path in web.ROUTES.items()}

    def test_localized_search_pages(self):
        self.assertEqual(len(self.pages), 8)
        for lang, html in self.pages.items():
            with self.subTest(lang=lang):
                t = self.words[lang]
                doc = Page(html)
                self.assertNotIn("{{", html)
                self.assertEqual(doc.one("html")["lang"], lang)
                self.assertEqual(doc.one("html")["dir"], "rtl" if lang == "ar" else "ltr")
                self.assertEqual(doc.one("link", rel="canonical")["href"], web.URLS[lang])
                self.assertNotIn("noindex", doc.one("meta", name="robots")["content"])
                self.assertEqual(doc.one("meta", name="description")["content"], t["description"])
                self.assertEqual(doc.one("meta", property="og:url")["content"], web.URLS[lang])
                self.assertEqual(doc.one("meta", property="og:title")["content"], t["title"])
                self.assertEqual(len(doc.all("h1")), 1)
                self.assertEqual(len(doc.all("link", rel="alternate")), len(web.alternates("home")))
                self.assertEqual({a["hreflang"]: a["href"] for a in doc.all("link", rel="alternate")},
                                 web.alternates("home"))
                self.assertEqual({a["hreflang"]: a["href"] for a in doc.all("a") if "hreflang" in a},
                                 web.ROUTES)
                self.assertEqual(doc.one("a", **{"aria-current": "page"})["lang"], lang)
                self.assertEqual(len(doc.all("meta", name="google-site-verification")),
                                 1 if lang == "zh-Hans" else 0)
                ids = [attr["id"] for _, attr in doc.elements if "id" in attr]
                self.assertEqual(len(ids), len(set(ids)))
                for link in doc.all("a"):
                    href = link["href"]
                    if href.startswith("#"):
                        self.assertIn(href[1:], ids)
                    elif link.get("data-event") == "demo_launch":
                        self.assertEqual(href, f"/demo/?lang={lang}&example=photos")
                self.assertEqual(html.count('data-event="demo_launch"'), 3)

        for key in ("title", "description", "accessTitle"):
            self.assertEqual(len({t[key] for t in self.words.values()}), len(web.LOCALES))

    def test_gesture_guide_and_full_demo(self):
        # 首页、设置里的原生术语和在线原型应对应同一轮改动。
        self.assertEqual(self.files["demo/index.html"], (web.ROOT / "Prototype/Luma.html").read_bytes())
        for lang, html in self.pages.items():
            with self.subTest(lang=lang):
                t = self.words[lang]
                Page(html).one("a", href="#gestures")
                section = html.split('<section id="gestures"', 1)[1].split("</section>", 1)[0]
                doc = Page(section)
                self.assertEqual(len(doc.all("dt")), 3)
                self.assertEqual(len(doc.all("dd")), 3)
                self.assertEqual(doc.one("a")["href"], f"/demo/?lang={lang}&example=photos")
                self.assertIn(t["gestureTitle"], t["gestureSettings"])
                for key in ("gestureTitle", "gestureHeadline", "gestureIntro", "gesturePinch",
                            "gestureParent", "gestureSpread", "gestureEnter", "gestureSwipe",
                            "gestureHistory", "gestureSettings"):
                    self.assertIn(t[key], unescape(section))
                self.assertNotIn("{gestures}", section)
        self.assertIn(web.URLS["en"] + "#gestures", self.files["llms.txt"].decode())

    def test_content_and_machine_readable_answers_agree(self):
        for lang, html in self.pages.items():
            with self.subTest(lang=lang):
                data = re.search(r'<script type="application/ld\+json">(.*?)</script>', html)
                graph = json.loads(data[1])["@graph"]
                entities = {item["@type"]: item for item in graph}
                product = entities["SoftwareApplication"]
                self.assertEqual(product["softwareVersion"], web.VERSION)
                self.assertEqual(product["url"], web.URLS[lang])
                self.assertEqual(product["screenshot"], web.ORIGIN + web.screenshot(lang, "light"))
                self.assertIn(self.words[lang]["gestureTitle"], product["featureList"])
                self.assertIn(self.words[lang]["keyRename"], product["featureList"])
                keys = unescape(html.split('<dl class="key-list">')[1].split("</dl>")[0])
                self.assertIn(self.words[lang]["keyRename"], keys)
                answers = entities["FAQPage"]["mainEntity"]
                visible = re.findall(r'<details id="faq-\w+">\s*<summary>(.*?)</summary>\s*<p>(.*?)</p>', html)
                self.assertEqual(len(visible), len(web.FAQ))
                self.assertIn(self.words[lang]["switchIntro"], [row["acceptedAnswer"]["text"] for row in answers])
                # 阿拉伯语正文用 bdi 固定组合键方向，结构化回答只含文字。
                self.assertEqual([(unescape(q), unescape(a.replace('<bdi dir="ltr">', '').replace('</bdi>', '')))
                                  for q, a in visible],
                                 [(row["name"], row["acceptedAnswer"]["text"]) for row in answers])
                for key in ("accessIntro", "filesBody", "desktopBody", "revokeBody"):
                    self.assertIn(self.words[lang][key], unescape(html))

    def test_access_question_links_to_permissions(self):
        # 授权用途与上传隐私是两个独立问题。保留原锚点，让新问答直达撤销方式。
        facts = self.files["llms.txt"].decode()
        self.assertIn(web.URLS["en"] + "#faq-access", facts)
        self.assertIn(self.words["en"]["accessA"], facts)
        for lang, html in self.pages.items():
            with self.subTest(lang=lang):
                t = self.words[lang]
                doc = Page(html)
                doc.one("details", id="faq-privacy")
                doc.one("details", id="faq-access")
                doc.one("section", id="permissions")
                question = html.split('<details id="faq-access">', 1)[1].split("</details>", 1)[0]
                self.assertIn(t["accessA"], unescape(question))
                Page(question).one("a", href="#permissions")

    def test_folder_size_menu_and_example(self):
        facts = self.files["llms.txt"].decode()
        self.assertIn(web.PAGE_URLS["pane"]["en"] + "#sizes", facts)
        self.assertIn(web.URLS["en"] + "#faq-sizes", facts)
        for key in ("sizesA", "sizesExample", "sizesScope"):
            self.assertIn(self.words["en"][key], facts)
        for lang, html in self.pages.items():
            with self.subTest(lang=lang):
                t = self.words[lang]
                path = web.ROUTES[lang] + web.PAGES["pane"]
                question = html.split('<details id="faq-sizes">', 1)[1].split("</details>", 1)[0]
                Page(question).one("a", href=path + "#sizes")
                self.assertIn(t["measure"], t["sizesA"])
                self.assertIn(t["sizesQ"], unescape(question))
                self.assertIn(t["sizesA"], unescape(re.sub(r"<[^>]+>", "", question)))
                data = re.search(r'<script type="application/ld\+json">(.*?)</script>', html)
                entities = {item["@type"]: item for item in json.loads(data[1])["@graph"]}
                self.assertIn(t["measure"], entities["SoftwareApplication"]["featureList"])
                guide = self.files[path.lstrip("/") + "index.html"].decode()
                Page(guide).one("a", href="#sizes")
                section = guide.split('<section id="sizes">', 1)[1].split("</section>", 1)[0]
                example = Page(section).one("a", **{"data-event": "demo_launch"})
                self.assertEqual(example["href"], f"/demo/?lang={lang}&example=photos")
                body = unescape(re.sub(r"<[^>]+>", "", section))
                for key in ("sizesTitle", "sizesA", "sizesExample", "sizesScope"):
                    self.assertIn(t[key], body)
                for key in ("projects", "branding", "sizeColumn", "moreActions", "measureHere"):
                    self.assertIn(t[key], t["sizesExample"])
                self.assertIn("∑", t["sizesExample"])
                self.assertIn("—", t["sizesScope"])

    def test_open_folder_in_terminal(self):
        facts = self.files["llms.txt"].decode()
        self.assertIn(web.URLS["en"] + "#faq-terminal", facts)
        self.assertIn(web.PAGE_URLS["pane"]["en"] + "#terminal", facts)
        self.assertIn(self.words["en"]["terminalA"], facts)
        for lang, html in self.pages.items():
            with self.subTest(lang=lang):
                t = self.words[lang]
                shortcuts = html.split('<section id="shortcuts"', 1)[1].split('</section>', 1)[0]
                self.assertIn(t["keyCopyPath"], unescape(shortcuts))
                self.assertIn(t["keyTerminal"], unescape(shortcuts))
                self.assertIn(t["terminalIntro"], unescape(shortcuts))
                Page(shortcuts).one("a", href="#faq-terminal")
                row = shortcuts.split('href="#faq-terminal"', 1)[1].split('</div>', 1)[0]
                self.assertEqual(re.findall(r'<kbd[^>]*>(.*?)</kbd>', row), ["⌥", "⌘", "T"])
                self.assertIn(t["externalApps"], t["terminalA"])
                self.assertIn("⌥⌘T", t["terminalA"])
                self.assertIn("Tabby", t["terminalA"])
                self.assertIn("VS Code", t["terminalIntro"])
                self.assertIn("Cursor", t["terminalIntro"])
                self.assertIn(t["tabbyFolder"], t["terminalTarget"])
                self.assertIn(t["tabbyContaining"], t["terminalTarget"])
                Page(html).one("details", id="faq-terminal")
                path = web.ROUTES[lang] + web.PAGES["pane"]
                guide = self.files[path.lstrip("/") + "index.html"].decode()
                self.assertIn("Tabby", Page(guide).one("meta", name="description")["content"])
                Page(guide).one("a", href="#terminal")
                Page(guide).one("a", href=web.ROUTES[lang] + "#faq-terminal")
                section = guide.split('<section id="terminal">', 1)[1].split("</section>", 1)[0]
                for key in ("terminalTitle", "terminalExample", "terminalTarget"):
                    self.assertIn(t[key], unescape(re.sub(r"<[^>]+>", "", section)))
                if lang == "ar":
                    self.assertIn('<bdi dir="ltr">⌥⌘T</bdi>', section)

    def test_sitemap_and_discovery(self):
        pages = ET.fromstring(self.files["sitemap.xml"])
        urls = {url: key for key, group in web.PAGE_URLS.items() for url in group.values()}
        self.assertEqual(len(pages), 24)
        self.assertEqual({p.findtext("{*}loc") for p in pages}, set(urls))
        policy = RobotFileParser()
        policy.parse(self.files["robots.txt"].decode().splitlines())
        self.assertEqual(policy.site_maps(), [f"{web.ORIGIN}/sitemap.xml"])
        for page in pages:
            url = page.findtext("{*}loc")
            self.assertEqual(len(page.findall("{*}link")), 9)
            self.assertEqual({link.get("hreflang"): link.get("href") for link in page.findall("{*}link")},
                             web.alternates(urls[url]))
            for bot in ("OAI-SearchBot", "Googlebot", "bingbot"):
                self.assertTrue(policy.can_fetch(bot, url))
            self.assertIn(url, self.files["llms.txt"].decode())
        self.assertNotIn("/demo/", self.files["sitemap.xml"].decode())

    def test_guides_and_search_metadata(self):
        # 以用户能看到的内容为准。对照每个地址的元数据，防止复制首页后遗留错误的规范链接。
        titles, descriptions = set(), set()
        for page, suffix in web.PAGES.items():
            for lang, root in web.ROUTES.items():
                with self.subTest(page=page, lang=lang):
                    url = web.ORIGIN + root + suffix
                    html = self.files[(root + suffix).lstrip("/") + "index.html"].decode()
                    t = self.words[lang]
                    doc = Page(html)
                    self.assertEqual(doc.one("html")["lang"], lang)
                    self.assertEqual(doc.one("html")["dir"], "rtl" if lang == "ar" else "ltr")
                    self.assertEqual(doc.one("link", rel="canonical")["href"], url)
                    self.assertEqual(doc.one("meta", property="og:url")["content"], url)
                    self.assertNotIn("noindex", doc.one("meta", name="robots")["content"])
                    self.assertEqual({a["hreflang"]: a["href"] for a in doc.all("link", rel="alternate")},
                                     web.alternates(page))
                    self.assertEqual({a["hreflang"]: a["href"] for a in doc.all("a") if "hreflang" in a},
                                     {code: path + suffix for code, path in web.ROUTES.items()})
                    self.assertEqual(doc.one("a", **{"aria-current": "page"})["href"], root + suffix)
                    doc.one("h1")
                    title = unescape(re.search(r"<title>(.+?)</title>", html)[1])
                    description = doc.one("meta", name="description")["content"]
                    self.assertEqual(doc.one("meta", property="og:title")["content"], title)
                    self.assertEqual(doc.one("meta", property="og:description")["content"], description)
                    titles.add(title)
                    descriptions.add(description)
                    self.assertIn("Twinly", title)
                    data = json.loads(re.search(r'<script type="application/ld\+json">(.*?)</script>', html)[1])
                    graph = {item["@type"]: item for item in data["@graph"]}
                    product = graph["SoftwareApplication"]
                    self.assertEqual(product["@id"], web.ORIGIN + "/#software")
                    self.assertEqual(product["identifier"], web.INFO["CFBundleIdentifier"])
                    self.assertEqual(product["installUrl"], web.URLS[lang] + "#install")
                    self.assertEqual(product["sameAs"], web.REPO)
                    self.assertEqual(graph["WebPage"]["url"], url)
                    self.assertEqual(graph["WebPage"]["name"], title)
                    self.assertEqual(graph["WebPage"]["description"], description)
                    if page == "home":
                        self.assertNotIn("TechArticle", graph)
                        # 同一篇文章可从问答直达特定章节。结构化关联只列出文章的规范地址。
                        articles = doc.all("a", **{"data-event": "article_click"})
                        self.assertEqual(set(graph["WebPage"]["relatedLink"]),
                                         {web.ORIGIN + urldefrag(item["href"]).url for item in articles})
                        continue
                    self.assertNotIn("FAQPage", graph)
                    self.assertNotIn("google-site-verification", html)
                    self.assertEqual(doc.one("meta", property="og:type")["content"], "article")
                    article = graph["TechArticle"]
                    self.assertEqual(article["headline"], t[page + "Heading"])
                    self.assertEqual(article["inLanguage"], lang)
                    self.assertEqual(article["url"], url)
                    self.assertEqual(article["about"]["@id"], product["@id"])
                    self.assertIn(article["headline"], unescape(html.split("<h1")[1].split("</h1>")[0]))
                    self.assertIn(t[page + "Intro"], unescape(html.split("<article ")[1]))
                    for source in article["citation"]:
                        self.assertTrue(doc.all("a", href=source))
                    crumbs = graph["BreadcrumbList"]["itemListElement"]
                    self.assertEqual([row["item"] for row in crumbs], [web.URLS[lang], url])
                    self.assertEqual(doc.one("a", **{"data-event": "article_click"})["href"],
                                     root + web.PAGES["switch" if page == "pane" else "pane"])
                    self.assertEqual(len(doc.all("a", href=root + "#faq-stats")), 1)
                    self.assertEqual([el["src"] for el in doc.all("script") if "src" in el],
                                     ["/analytics.js", "/demo.js"])
                    for marker in ("caption", 'id="preferences"', 'id="consent"'):
                        self.assertIn(marker, html)
                    if page == "switch":
                        # 同一条 F2 命令按点击目标分流，八语指南都要能直达别名操作。
                        doc.one("a", href="#alias")
                        doc.one("section", id="alias")
                        names = unescape(html.split('<section id="alias">')[1].split("</section>")[0])
                        for key in ("aliasBody", "aliasInline", "groupNames"):
                            self.assertIn(t[key], names)
                        self.assertEqual(description, t["switchDescription"])
                        self.assertEqual(len(doc.all("th", scope="row")), 4)
                        for key in ("⌘O", "Return", "Enter", "F2", "⌘C", "⌥⌘V", "⌘X", "⌘V"):
                            self.assertIn(">" + key + "</kbd>", html)
                    else:
                        self.assertEqual(len(doc.all("section", **{"class": "step"})), 3)
                        self.assertIn("Aurora" + t["suffix"] + ".jpg", html)
                        doc.one("a", href=root + "#demo", **{"class": "gesture-demo"})
        self.assertEqual((len(titles), len(descriptions)), (24, 24))

    def test_every_internal_link(self):
        # 检查跨页和同页引用，含语言切换、目录、统计说明、示例照片及问答链接。
        documents = {web.ORIGIN + "/" + name[:-len("index.html")]: Page(data.decode())
                     for name, data in self.files.items() if name.endswith("index.html") and name != "demo/index.html"}
        for url, doc in documents.items():
            ids = [attrs["id"] for _, attrs in doc.elements if "id" in attrs]
            self.assertEqual(len(ids), len(set(ids)), url)
            for tag in doc.all("a"):
                target = urlparse(urljoin(url, tag["href"]))
                if target.netloc != urlparse(web.ORIGIN).netloc:
                    continue
                if target.path == "/demo/":
                    self.assertEqual(target.query, 'lang=' + doc.one("html")["lang"] + '&example=photos')
                    continue
                self.assertFalse(target.query, tag)
                address = web.ORIGIN + target.path
                self.assertIn(address, documents, (url, tag))
                if target.fragment:
                    self.assertIn(target.fragment, {a.get("id") for _, a in documents[address].elements},
                                  (url, tag))

    def test_pages_source(self):
        head = "a" * 40
        env = {"CF_PAGES": "1", "CF_PAGES_BRANCH": "main", "CF_PAGES_COMMIT_SHA": head}
        build_pages.check_source(env, head)
        for invalid in ({}, {**env, "CF_PAGES_BRANCH": "feature"}, {**env, "CF_PAGES_COMMIT_SHA": "b" * 40}):
            with self.assertRaises(ValueError):
                build_pages.check_source(invalid, head)

    def test_pages_project(self):
        project = json.loads((web.ROOT / "Scripts/pages_project.json").read_text(encoding="utf-8"))
        config = project["source"]["config"]
        self.assertEqual(project["source"]["type"], "github")
        self.assertEqual(f"https://github.com/{config['owner']}/{config['repo_name']}", web.REPO)
        self.assertEqual(project["production_branch"], config["production_branch"])
        self.assertEqual(config["production_branch"], "main")
        self.assertTrue(config["production_deployments_enabled"])
        self.assertEqual(config["preview_deployment_setting"], "none")
        self.assertEqual(project["build_config"]["destination_dir"], "_site")

        def watches(path):
            return (any(fnmatchcase(path, pattern) for pattern in config["path_includes"]) and
                    not any(fnmatchcase(path, pattern) for pattern in config["path_excludes"]))

        for source in ("Prototype/Luma.html", "Prototype/Website/content.json",
                       "Prototype/Website/images/windows/en-dark.webp", "Prototype/Translations.json",
                       "Sources/Twinly/Localization/Messages.json", "Resources/Info.plist",
                       "Docs/Twinly-Light.png", "Docs/Twinly-Dark.png", "Scripts/build_pages.py",
                       "Scripts/build_website.py", "Scripts/test_website.py", "Scripts/sync_prototype.py",
                       "Prototype/Website/releases.json", "Prototype/Website/manual-download.json",
                       "Scripts/releases.py"):
            self.assertTrue(watches(source), source)
        for source in ("README.md", "Prototype/Website/README.md", "Sources/Twinly/Application.swift"):
            self.assertFalse(watches(source), source)

    def test_candidate_keeps_demo_and_canonical_but_excludes_tracking(self):
        candidate = web.site_files(self.words, "", candidate=True)
        self.assertEqual(set(candidate), set(self.files) - {"analytics.js"})
        self.assertEqual(candidate["demo/index.html"], self.files["demo/index.html"])
        self.assertIn(b"X-Robots-Tag: noindex", candidate["_headers"])
        self.assertNotIn(b"/demo/*", candidate["_headers"])
        self.assertIn(b"/demo/*", self.files["_headers"])
        for key, suffix in web.PAGES.items():
            for lang, path in web.ROUTES.items():
                html = candidate[(path + suffix).lstrip("/") + "index.html"].decode()
                page = Page(html)
                self.assertEqual(page.one("link", rel="canonical")["href"], web.PAGE_URLS[key][lang])
                self.assertIn("noindex", page.one("meta", name="robots")["content"])
                for marker in ("google-site-verification", "analytics.js", 'id="preferences"', 'id="consent"'):
                    self.assertNotIn(marker, html)
        for lang, path in web.ROUTES.items():
            html = candidate[path.lstrip("/") + "index.html"].decode()
            doc = Page(html)
            self.assertIn("noindex", doc.one("meta", name="robots")["content"])
            self.assertEqual(doc.one("link", rel="canonical")["href"], web.URLS[lang])
            self.assertNotIn("google-site-verification", html)
            self.assertNotIn("analytics.js", html)
            self.assertNotIn("{{", html)
            self.assertFalse(doc.all("button", id="preferences"))
            self.assertFalse(doc.all("aside", id="consent"))
            self.assertNotIn(self.words[lang]["consent"], unescape(html))
            answer = self.words[lang]["candidateStatsA"]
            self.assertIn(answer, unescape(html.split('<details id="faq-stats">')[1].split("</details>")[0]))
            self.assertNotIn(answer, unescape(self.pages[lang]))
            graph = json.loads(re.search(r'<script type="application/ld\+json">(.*?)</script>', html)[1])["@graph"]
            faq = next(item for item in graph if item["@type"] == "FAQPage")
            self.assertIn(answer, [row["acceptedAnswer"]["text"] for row in faq["mainEntity"]])
            self.assertEqual(doc.one("a", **{"class": "gesture-demo"})["href"],
                             f"/demo/?lang={lang}&example=photos")
        with self.assertRaises(ValueError):
            web.site_files(self.words, "public-test-placeholder", candidate=True)

    def test_reproducible_zip(self):
        first, second = BytesIO(), BytesIO()
        web.write_archive(first, self.files)
        web.write_archive(second, dict(reversed(list(self.files.items()))))
        self.assertEqual(first.getvalue(), second.getvalue())
        with zipfile.ZipFile(first) as archive:
            self.assertEqual(archive.namelist(), sorted(self.files))
            for name, data in self.files.items():
                self.assertEqual(archive.read(name), data)

    def test_indexnow_verification_is_isolated(self):
        # 在内存里使用占位串。仅额外生成一个根目录验证文件，正文、链接、站点地图全部不变。
        key = "ab" * 16
        published = web.site_files(self.words, "public-test-placeholder", indexnow_key=key)
        self.assertEqual(published.pop(key + ".txt"), key.encode())
        self.assertEqual(set(published), set(self.files))
        for name, data in published.items():
            self.assertEqual(data, self.files[name], name)
        with self.assertRaises(ValueError):
            web.site_files(self.words, "", candidate=True, indexnow_key=key)
        for invalid in ("../" + key, key + ".txt", "ABC", key + "\n" + key, "g" * 32):
            with self.assertRaises(ValueError):
                web.site_files(self.words, "", indexnow_key=invalid)

    def test_static_assets_and_tracking_boundary(self):
        # 分享图、主题预览图和脚本来自同一个发布包。拒绝把工作树中的任意文件带入 ZIP。
        for name in self.files:
            self.assertFalse(name.startswith(("/", ".")))
            self.assertNotIn("..", name)
            self.assertTrue(name in {"_headers", "404.html", "robots.txt", "llms.txt", "sitemap.xml",
                                     "Twinly.svg", "style.css", "analytics.js", "demo.js", "demo/index.html",
                                     "appcast.xml", "latest.json"}
                            or re.fullmatch(r"(?:[a-z]{2}/)?(?:guides/(?:windows-to-mac|dual-pane)/)?index\.html", name)
                            or re.fullmatch(r"images/(?:windows/)?[\w-]+\.(?:png|jpg|webp)", name), name)
        for lang, html in self.pages.items():
            doc = Page(html)
            scripts = [tag["src"] for tag in doc.all("script") if "src" in tag]
            self.assertEqual(scripts, ["/analytics.js", "/demo.js"])
            self.assertIn("hidden", doc.one("button", id="preferences"))
            self.assertIn("hidden", doc.one("aside", id="consent"))
            for tag in doc.all("img") + doc.all("source"):
                src = tag.get("src") or tag.get("srcset")
                if src:
                    self.assertTrue(src.startswith("/") and src[1:] in self.files)
            image = doc.one("meta", property="og:image")["content"]
            self.assertIn(urlparse(image).path.lstrip("/"), self.files)
            self.assertEqual(doc.one("img", id="screenshot")["src"], web.screenshot(lang, "light"))
        preview = web.render("zh-Hans", self.words["zh-Hans"], preview=True)
        self.assertEqual(preview, web.PREVIEW.read_text(encoding="utf-8"))
        self.assertIn(self.words["zh-Hans"]["candidateStatsA"], unescape(preview))
        self.assertFalse(Page(preview).all("button", id="preferences"))
        self.assertFalse(Page(preview).all("aside", id="consent"))
        for html in (preview, self.files["demo/index.html"].decode(), self.files["404.html"].decode()):
            self.assertIn("noindex", Page(html).one("meta", name="robots")["content"])
            for marker in ("analytics.js", "pvuv.ai", "googletagmanager.com", "google-site-verification"):
                self.assertNotIn(marker, html)


class ManualDownloadTests(unittest.TestCase):
    """普通 DMG 仅在官网提供手动下载，不能成为应用内更新。"""

    record = {
        "version": "0.3.0", "build": 5, "minimum": "13.0", "length": 2097152,
        "sha256": "ab" * 32, "date": "2026-12-23", "preview": 1, "commit": "cd" * 20,
    }

    def test_manual_download_is_pinned_to_a_prerelease(self):
        self.assertIsNone(releases.manual_download({}))
        item = releases.manual_download(self.record)
        self.assertIsInstance(item, releases.ManualDownload)
        self.assertEqual(item.filename, "Twinly-0.3.0-universal.dmg")
        self.assertEqual(item.url, "https://github.com/bsqgm/Twinly/releases/download/"
                         "v0.3.0-preview.1/Twinly-0.3.0-universal.dmg")
        with self.assertRaises(ValueError):
            releases.update_files([item], b"invalid")
        revised = releases.manual_download({**self.record, "preview": 2})
        self.assertEqual(revised.url, item.url.replace("-preview.1/", "-preview.2/"))
        # 确保构建真实读取独立的手动下载清单，避免只测到替身。
        raw = json.loads((web.WEB / "manual-download.json").read_text(encoding="utf-8"))
        self.assertEqual(web.MANUAL, releases.manual_download(raw))

    def test_inline_names_match_the_download(self):
        # 只给 0.3.0-preview.1 留下旧对话框的说明，源码演示内容始终存在。
        for version, preview in (("0.3.0", 1), ("0.3.0", 2), ("0.3.1", 1)):
            item = releases.manual_download({**self.record, "version": version, "preview": preview})
            with patch.multiple(web, MANUAL=item, RELEASES=[]):
                words = web.translations()
                facts = web.facts(words)
                for lang, text in words.items():
                    with self.subTest(version=version, preview=preview, lang=lang):
                        guide = unescape(web.render(lang, text, page="switch"))
                        self.assertIn(text["aliasInline"], guide)
                        legacy = (version, preview) == ("0.3.0", 1)
                        home = unescape(web.render(lang, text))
                        self.assertEqual(text["manualDialogNotes"] in home, legacy)
                        self.assertEqual(text["manualNotes"] in home, not legacy)
                        if legacy and lang == "ar":
                            self.assertIn('<bdi dir="ltr">0.3.0-preview.1</bdi>', guide)
                        self.assertEqual(text["manualNames"] in re.sub(r"<[^>]+>", "", guide), legacy)
                self.assertIn(words["en"]["aliasInline"], facts)
                self.assertEqual(words["en"]["manualNames"] in facts, (version, preview) == ("0.3.0", 1))

    def test_desktop_permissions_match_the_download(self):
        # 旧包、同版本的新预览包、后续版本和仅源码页分别检查，避免旧版授权说明常驻。
        for version, build, preview, legacy in (("0.3.0", 5, 1, True), ("0.3.1", 6, 1, True),
                                                ("0.3.1", 7, 2, False), ("0.3.2", 7, 1, False),
                                                (None, None, None, False)):
            record = {**self.record, "version": version, "preview": preview, "build": build} if version else {}
            item = releases.manual_download(record)
            with patch.multiple(web, MANUAL=item, RELEASES=[], VERSION=version or web.SOURCE_VERSION):
                words = web.translations()
                facts = web.facts(words)
                self.assertEqual(words["en"]["manualDesktop"] in facts, legacy)
                self.assertEqual(words["en"]["desktopAccess"] in facts, not legacy)
                for key in ("filesBody", "desktopBody", "finderA", "reinstallA"):
                    self.assertIn(words["en"][key], facts)
                for lang, text in words.items():
                    with self.subTest(version=version, preview=preview, lang=lang):
                        home = web.render(lang, text)
                        section = home.split('<section id="permissions"', 1)[1].split("</section>", 1)[0]
                        page = Page(section)
                        page.one("a", href="#faq-reinstall")
                        self.assertIn(text["reinstallQ"], unescape(section))
                        self.assertIn(text["desktopBody"], unescape(section))
                        self.assertEqual(text["manualDesktop"] in unescape(section), legacy)
                        self.assertEqual(text["desktopAccess"] in unescape(section), not legacy)
                        if legacy:
                            self.assertIn(f"<bdi>Twinly {version}</bdi>", section)
                        link = "https://support.apple.com/guide/mac-help/mchl4cedafb6/mac"
                        self.assertEqual(len(page.all("a", href=link)), int(legacy))

    def test_folder_size_defaults_match_the_download(self):
        # 旧安装包与源码可有相同版本号。默认开关、下载摘要和更新日志都以实际构建为准。
        for version, build, manual in (("0.3.1", 6, True), ("0.3.2", 7, True), ("0.3.2", 8, False),
                                       ("0.3.3", 8, False), ("0.3.3", None, False)):
            record = {**self.record, "version": version, "build": build} if build else {}
            item = releases.manual_download(record)
            with patch.multiple(web, MANUAL=item, RELEASES=[], VERSION=version, SOURCE_VERSION="0.3.3"):
                words = web.translations()
                facts = web.facts(words)
                self.assertIn(words["en"]["sizesA"], facts)
                self.assertEqual(words["en"]["sizesNotes"] in facts, not manual)
                for lang, t in words.items():
                    with self.subTest(version=version, build=build, lang=lang):
                        self.assertIn(version, t["sizesManual"])
                        self.assertEqual(t["sizesA"], t["sizesManual" if manual else "sizesAuto"])
                        home = web.render(lang, t)
                        notes = home.split('<section id="releases"', 1)[1].split("</section>", 1)[0]
                        visible = unescape(re.sub(r"<[^>]*>", "", notes))
                        self.assertIn("Twinly " + version, visible)
                        self.assertEqual(t["sizesNotes"] in visible, not manual)
                        self.assertEqual(t["terminalNotes"] in visible, build == 7)
                        if not manual:
                            for label in ("∑", t["statusOn"], t["statusOff"], t["viewSettings"]):
                                self.assertIn(label, visible)
                        if item:
                            self.check_download_sections(home, t, item)
                            self.assertEqual(t["description"] == t["sizesDescription"], not manual)
                            self.assertEqual(Page(home).one("meta", property="og:description")["content"], t["description"])
                            self.assertIn(t["manualUpdates"], visible)
                        for html in (home, web.render(lang, t, page="pane")):
                            body = unescape(re.sub(r"<[^>]+>", "", html.split("<body", 1)[1]))
                            self.assertEqual(t["sizesManual"] in body, manual)
                            self.assertEqual(t["sizesAuto"] in body, not manual)
                            if lang == "ar" and manual:
                                self.assertIn(f'<bdi dir="ltr">Twinly {version}</bdi>', html)

    def test_terminal_notice_matches_the_download(self):
        # 源码和旧包可以同版本。只在旧包仍提供下载时提示单独构建，不能把新功能写进旧包的功能清单。
        for version, build, preview, legacy in (("0.3.1", 6, 1, True), ("0.3.1", 7, 2, False),
                                                ("0.3.2", 7, 1, False), ("0.3.3", 8, 1, False),
                                                ("0.3.3", None, None, False)):
            record = {**self.record, "version": version, "build": build, "preview": preview} if build else {}
            item = releases.manual_download(record)
            with patch.multiple(web, MANUAL=item, RELEASES=[], VERSION=version, SOURCE_VERSION="0.3.3"):
                words = web.translations()
                facts = web.facts(words)
                self.assertEqual(words["en"]["terminalLegacy"] in facts, legacy)
                self.assertEqual(words["en"]["legacyManualDescription"] in facts, legacy)
                for lang, t in words.items():
                    with self.subTest(version=version, build=build, lang=lang):
                        self.assertIn(version, t["terminalLegacy"])
                        self.assertIn("Tabby", t["description"])
                        self.assertEqual(t["terminalLegacy"] in t["terminalA"], legacy)
                        home = web.render(lang, t)
                        guide = web.render(lang, t, page="pane")
                        notes = home.split('<section id="releases"', 1)[1].split("</section>", 1)[0]
                        visible = unescape(re.sub(r"<[^>]*>", "", notes))
                        self.assertEqual(t["manualNotes"] in visible, legacy)
                        self.assertEqual(t["terminalNotes"] in visible, build == 7)
                        if lang == "ar" and build == 7:
                            self.assertIn('<bdi dir="ltr">⌥⌘T</bdi>', notes)
                        if item:
                            self.check_download_sections(home, t, item)
                            expected = {6: "legacyManualDescription", 7: "manualDescription", 8: "sizesDescription"}
                            self.assertEqual(t["description"], t[expected[build]])
                        self.assertEqual(t["paneDescription"] == t["legacyPaneDescription"], legacy)
                        for html, key, description in ((home, 'id="shortcuts"', t["description"]),
                                                       (guide, 'id="terminal"', t["paneDescription"])):
                            content = html.split('<section ' + key, 1)[1].split("</section>", 1)[0]
                            self.assertEqual(t["terminalLegacy"] in unescape(content), legacy)
                            schema = re.search(r'<script type="application/ld\+json">(.*?)</script>', html)
                            graph = {row["@type"]: row for row in json.loads(schema[1])["@graph"]}
                            self.assertEqual(t["keyTerminal"] in graph["SoftwareApplication"]["featureList"], not legacy)
                            self.assertEqual(Page(html).one("meta", property="og:description")["content"], description)
                            self.assertEqual(graph["WebPage"]["description"], description)

    def test_manual_download_rejects_malformed_records(self):
        invalid = {
            "version": ["0.3", "0.3.0/../other", "0.3.0-rc1", "0.03.0"],
            "minimum": ["13", "13.0/"], "date": ["2026-02-30", "2026-1-9"],
            "sha256": ["a" * 63, "Z" * 64], "commit": ["cd" * 19, "AB" * 20],
            "preview": [0, -1, "1", True], "build": [0, True], "length": [-1, 1.5],
            "url": ["https://example.com/other.dmg"], "tag": ["v0.3.0"],
            "filename": ["other.dmg"], "signature": ["A" * 86 + "=="],
        }
        for key, values in invalid.items():
            for value in values:
                with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                    releases.manual_download({**self.record, key: value})
        for invalid_data in (None, [], "0.3.0", 1, {"releases": []}):
            with self.subTest(invalid=invalid_data), self.assertRaises(ValueError):
                releases.manual_download(invalid_data)
        for key in self.record:
            with self.subTest(missing=key), self.assertRaises(ValueError):
                releases.manual_download({k: v for k, v in self.record.items() if k != key})

    def test_manual_download_in_summary_but_not_sparkle_feed(self):
        item = releases.manual_download(self.record)
        # 留出比下载包更高的源码版本及系统要求，避免从开发中的 Info.plist 串入下载区。
        with patch.multiple(web, MANUAL=item, RELEASES=[], FEED=None, VERSION=item.version,
                            SOURCE_VERSION="0.4.0"), patch.dict(web.INFO, LSMinimumSystemVersion="14.0"):
            words = web.translations()
            for candidate in (False, True):
                files = web.site_files(words, "", candidate=candidate)
                self.assertEqual(json.loads(files["latest.json"]),
                                 {"version": item.version, "build": item.build, "channel": "manual"})
                self.assertLessEqual(len(files["latest.json"]), 1024)
                self.assertNotIn("appcast.xml", files)
                self.assertFalse(any(name.endswith((".dmg", ".sha256")) for name in files))
                self.assertIn(item.url, files["llms.txt"].decode())
                self.assertIn(words["en"]["manualUpdates"], files["llms.txt"].decode())
                self.assertIn(web.URLS["en"] + "#faq-updates", files["llms.txt"].decode())
                for lang, root in web.ROUTES.items():
                    with self.subTest(lang=lang, candidate=candidate):
                        text = words[lang]
                        self.assertIn("macOS 14", text["sourceRequirements"])
                        self.assertIn("macOS 13", text["requirements"])
                        html = files[root.lstrip("/") + "index.html"].decode()
                        self.check_download_sections(html, text, item)
                        self.assertIn(text["manualInfo"], text["installA"])
                        self.assertEqual(text["updatesA"], text["manualUpdates"])
                        # 旧版菜单与新版设置入口均应在问答和更新日志中可查。
                        for key in ("checkUpdates", "automaticUpdates", "updateTitle", "releaseNotes"):
                            self.assertIn(text[key], text["manualUpdates"])
                        self.assertNotIn(text["noRelease"], text["manualUpdates"])
                        for marker in ("0.3.3", "8", "DMG", "Apple"):
                            self.assertIn(marker, text["manualUpdates"])
                        notes = html.split('<section id="releases"', 1)[1].split("</section>", 1)[0]
                        self.assertIn(text["manualUpdates"], unescape(notes))
                        question = html.split('<details id="faq-updates">', 1)[1].split("</details>", 1)[0]
                        Page(question).one("a", href="#releases")
                        self.assertIn(text["manualUpdates"], unescape(question))
                        self.assertIn("open dist/Twinly-0.4.0-universal.dmg", html)
                        for suffix in web.PAGES.values():
                            page = files[(root + suffix).lstrip("/") + "index.html"].decode()
                            data = re.search(r'<script type="application/ld\+json">(.*?)</script>', page)
                            graph = {row["@type"]: row for row in json.loads(data[1])["@graph"]}
                            product = graph["SoftwareApplication"]
                            self.assertEqual(product["downloadUrl"], item.url)
                            self.assertEqual(product["softwareVersion"], item.version)
                            self.assertEqual(product["operatingSystem"], "macOS 13.0+")
                            if suffix:
                                self.assertIn(f'href="{root}#install"', page)
                            else:
                                answers = [row["acceptedAnswer"]["text"]
                                           for row in graph["FAQPage"]["mainEntity"]]
                                self.assertIn(text["installA"], answers)
                                self.assertIn(text["manualUpdates"], answers)
            chinese = words["zh-Hans"]
            self.check_download_sections(web.render("zh-Hans", chinese, preview=True), chinese, item)

    def check_download_sections(self, html, text, item):
        # 单独检查两个入口，防止只剩更新日志中的一个可点击链接。
        hero = html.split("<body", 1)[1].split("<main", 1)[0]
        install = html.split('<section id="install"', 1)[1].split("</main>", 1)[0]
        self.assertIn(text["manualWarning"], unescape(hero))
        self.assertIn(item.sha256, install)
        Page(install).one("details", id="checksum")
        Page(install).one("a", href=item.url + ".sha256")
        self.assertIn("shasum -a 256 ~/Downloads/" + item.filename, install)
        self.assertIn(text["manualSafety"], unescape(install))
        self.assertTrue(any(link["href"].startswith("https://support.apple.com/")
                            for link in Page(install).all("a")))
        for section in (hero, install.split('<section id="releases"', 1)[0]):
            button = Page(section).one("a", **{"data-event": "download_click"})
            self.assertEqual(button["href"], item.url)
            self.assertEqual(button["data-version"], item.version)
            self.assertIn(text["manualDownload"], unescape(section))


class ReleaseTests(unittest.TestCase):
    """仅在内存中生成临时密钥，签名测试 XML。没有私钥或假安装包进入仓库。"""

    @classmethod
    def setUpClass(cls):
        cls.team = "ABCDEFGHIJ"
        cls.items = [
            releases.Release(version, build, "13.0", 6291456, "b" * 64, "A" * 86 + "==",
                             "2026-12-20", {lc: f"{lc} · 更新 <test> & 说明\n{version}" for lc in web.LOCALES})
            for version, build in [("0.2.9", 4), ("0.2.8", 3)]
        ]
        source = releases.unsigned_feed(cls.items, web.INFO, cls.team)
        keys = json.loads(subprocess.check_output(["node", "-e", """
const {generateKeyPairSync, sign} = require('node:crypto');
const {publicKey, privateKey} = generateKeyPairSync('ed25519');
const key = publicKey.export({format: 'jwk'});
const sig = sign(null, require('node:fs').readFileSync(0), privateKey);
process.stdout.write(JSON.stringify({
    publicKey: Buffer.from(key.x, 'base64url').toString('base64'), signature: sig.toString('base64')
}));
"""], input=source, timeout=15))
        cls.data = {**keys, "team": cls.team, "releases": [asdict(item) for item in cls.items]}
        cls.records, cls.feed = releases.catalog(cls.data, web.INFO)

    def test_unsigned_or_modified_catalog_is_rejected(self):
        data = self.data
        bad = {"version": "0.3.0/../../other", "build": 3, "length": -1, "minimum": "13",
               "sha256": "password", "signature": "x", "notes": {"en": "missing"},
               "date": "2026-02-31"}
        for key, value in list(bad.items()) + [("length", 1234), ("version", "0.3.0")]:
            changed = [{**data["releases"][0], key: value}, data["releases"][1]]
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                releases.catalog({**data, "releases": changed}, web.INFO)
        with self.assertRaises(ValueError):
            releases.catalog({**data, "team": "1234567890"}, web.INFO)
        with self.assertRaises(ValueError):
            releases.catalog({"releases": data["releases"]}, web.INFO)
        with self.assertRaises(ValueError):
            releases.update_files(self.items, None)

    def test_unreleased_system_requirement_does_not_change_public_download(self):
        with patch.multiple(web, RELEASES=self.records, FEED=self.feed, VERSION=self.records[0].version), \
                patch.dict(web.INFO, LSMinimumSystemVersion="14.0"):
            for lang, text in web.translations().items():
                with self.subTest(lang=lang):
                    self.assertIn("macOS 14", text["sourceRequirements"])
                    self.assertIn("macOS 13", text["requirements"])
                    self.assertIn("macOS 13.0+", web.structured_data(lang, text, "home"))

    def test_source_only_when_neither_package_exists(self):
        with patch.multiple(web, RELEASES=[], MANUAL=None, FEED=None, VERSION=web.SOURCE_VERSION):
            words = web.translations()
            files = web.site_files(words, "")
            self.assertNotIn("appcast.xml", files)
            self.assertIsNone(json.loads(files["latest.json"]))
            for lang, root in web.ROUTES.items():
                html = files[root.lstrip("/") + "index.html"].decode()
                self.assertNotIn("downloadUrl", html)
                self.assertNotIn('data-event="download_click"', html)
                self.assertIn(words[lang]["noRelease"], unescape(html))
                self.assertEqual(words[lang]["updatesA"], words[lang]["sourceUpdates"])
                self.assertIn(words[lang]["checkUpdates"], words[lang]["updatesA"])
                self.assertIn(words[lang]["updateTitle"], words[lang]["updatesA"])
                self.assertIn(words[lang]["updatesA"], unescape(html))
                self.assertNotIn(words[lang]["manualUpdates"], unescape(html))
                self.assertIn(words[lang]["reinstallA"], unescape(html))
                self.assertIn("Xcode", words[lang]["installA"])

    def test_downloads_website_and_appcast_agree(self):
        # 模拟源码先于正式版的正常开发状态。公开版本只能跟随最新签名发布记录。
        latest = self.records[0]
        manual = releases.manual_download(ManualDownloadTests.record)
        with patch.multiple(web, RELEASES=self.records, MANUAL=manual, FEED=self.feed, VERSION=latest.version):
            words = web.translations()
            files = web.site_files(words, "")
            # 即使手动安装版版本号更高，正式版也应接管所有公开下载入口。
            self.assertNotIn(manual.url, files["llms.txt"].decode())
            self.assertNotIn(words["en"]["manualDesktop"], files["llms.txt"].decode())
            self.assertNotIn(words["en"]["manualDesktop"], unescape(files["en/index.html"].decode()))
            self.assertIn(latest.url, files["llms.txt"].decode())
            self.assertEqual(files["appcast.xml"], self.feed)
            self.assertEqual(json.loads(files["latest.json"]), {"version": latest.version, "build": latest.build})
            xml = ET.fromstring(files["appcast.xml"]).find("channel")
            ns = "{" + releases.SPARKLE + "}"
            self.assertEqual(xml.findtext(ns + "bundleIdentifier"), web.INFO["CFBundleIdentifier"])
            self.assertEqual(len(xml.findall("item")), len(self.records))
            for item, row in zip(xml.findall("item"), self.records):
                self.assertEqual(item.find("enclosure").get("url"), row.url)
                self.assertEqual(item.find("enclosure").get(ns + "edSignature"), row.signature)
                self.assertEqual(item.findtext(ns + "version"), str(row.build))
                self.assertEqual(item.findtext(ns + "shortVersionString"), row.version)
                self.assertEqual(len(item.findall("description")), 8)
            for lang, route in web.ROUTES.items():
                with self.subTest(lang=lang):
                    html = files[route.lstrip("/") + "index.html"].decode()
                    doc = Page(html)
                    self.assertNotIn(manual.url, html)
                    self.assertNotIn(words[lang]["manualWarning"], unescape(html))
                    self.assertEqual(words[lang]["updatesA"], words[lang]["signedUpdates"])
                    self.assertNotIn(words[lang]["manualUpdates"], unescape(html))
                    links = doc.all("a", **{"data-event": "download_click"})
                    self.assertEqual([a["href"] for a in links], [latest.url] * 3 + [self.records[1].url])
                    self.assertEqual([a["data-version"] for a in links], [latest.version] * 3 + [self.records[1].version])
                    self.assertIn(latest.notes[lang], unescape(html))
                    self.assertNotIn("<test>", html)
                    self.assertIn("open dist/Twinly-" + web.SOURCE_VERSION + "-universal.dmg", html)
                    self.assertNotIn("Xcode", words[lang]["description"] + words[lang]["installA"])
                    for suffix in web.PAGES.values():
                        page = files[(route + suffix).lstrip("/") + "index.html"].decode()
                        product = json.loads(re.search(r'<script type="application/ld\+json">(.*?)</script>', page)[1])["@graph"][1]
                        self.assertEqual(product["downloadUrl"], latest.url)
                        self.assertEqual(product["softwareVersion"], latest.version)
                        self.assertEqual(product["releaseNotes"], web.URLS[lang] + "#releases")


if __name__ == "__main__":
    unittest.main()
