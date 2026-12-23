// 官网的所有示例文件只存在于当前页面。评审页不加载统计模块，正式页拒绝统计也可完整使用。
(() => {
  "use strict";

  // 只发送固定动作，不把照片名、快捷键事件对象或反馈文案交给统计模块。
  function action(name) {
    document.dispatchEvent(new CustomEvent("twinly-action", { detail: name }));
  }

  // 首次访问跟随系统。手动切换后，页首和大图共用这一选择，不修改系统及应用偏好。
  const systemTheme = window.matchMedia("(prefers-color-scheme: dark)");
  const themeButtons = document.querySelectorAll(".theme-switch");
  const themeLabels = themeButtons[0].dataset;
  const screenshot = document.querySelector("#screenshot");
  const darkShot = document.querySelector("#dark-shot");
  const viewer = document.querySelector("#viewer");
  const largeImage = viewer?.querySelector("img");
  let manualTheme = false;

  function setTheme(dark) {
    document.documentElement.dataset.theme = dark ? "dark" : "light";
    // 只切换 picture 的匹配条件，避免在脚本里再维护一套图片路径。
    if (manualTheme && darkShot) darkShot.media = dark ? "all" : "not all";
    if (viewer?.open) largeImage.src = dark ? darkShot.srcset : screenshot.src;
    for (const button of themeButtons) {
      button.setAttribute("aria-label", dark ? themeLabels.light : themeLabels.dark);
    }
  }

  setTheme(systemTheme.matches);
  systemTheme.addEventListener("change", event => {
    if (!manualTheme) setTheme(event.matches);
  });
  for (const button of themeButtons) {
    button.addEventListener("click", () => {
      manualTheme = true;
      setTheme(document.documentElement.dataset.theme !== "dark");
      action("theme_switch");
    });
  }

  // 在小屏上提供可横向查看的原图。浏览器负责对话框焦点、Esc 退出和焦点还原。
  document.querySelector(".preview")?.addEventListener("click", () => {
    largeImage.src = screenshot.currentSrc || screenshot.src;
    viewer.showModal();
    viewer.querySelector(".viewer-scroll").scrollTo(0, 0);
    action("preview_open");
  });
  viewer?.addEventListener("click", event => {
    if (event.target === viewer) viewer.close();
  });

  // 移动端导航打开时，选择锚点、点到外部、移出焦点或按 Esc 都会收起。
  const menu = document.querySelector(".menu-switch");
  const nav = document.querySelector("#navigation");
  const languages = document.querySelector(".languages");
  function toggleMenu(open) {
    nav.classList.toggle("open", open);
    menu.setAttribute("aria-expanded", String(open));
    menu.setAttribute("aria-label", open ? menu.dataset.close : menu.dataset.open);
    menu.querySelector("use").setAttribute("href", open ? "#close" : "#menu");
  }
  menu.addEventListener("click", event => {
    const open = !nav.classList.contains("open");
    toggleMenu(open);
    // 移动导航在文档中早于展开按钮，键盘打开后要把焦点送到第一个链接。
    if (open && event.detail === 0) nav.querySelector("a").focus();
  });
  window.matchMedia("(max-width: 850px)").addEventListener("change", () => toggleMenu(false));
  document.addEventListener("click", event => {
    if (!languages.contains(event.target)) languages.open = false;
    if (nav.classList.contains("open") && !menu.contains(event.target)) toggleMenu(false);
  });
  document.addEventListener("focusin", event => {
    if (!languages.contains(event.target)) languages.open = false;
    if (nav.classList.contains("open") && !menu.contains(event.target) && !nav.contains(event.target)) {
      toggleMenu(false);
    }
  });
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && languages.open) {
      languages.open = false;
      languages.querySelector("summary").focus();
    }
    if (event.key === "Escape" && nav.classList.contains("open")) {
      toggleMenu(false);
      menu.focus();
    }
  });

  // 指南与首页共用语言、主题及导航。读指南时不挂载演示，也不接管任何功能键。
  const demo = document.querySelector("#demo");
  if (!demo) return;

  // 从指南和下载页直接进入时，只展开对应的问答、文件校验或源码安装步骤。
  function revealDetails() {
    const item = document.getElementById(location.hash.slice(1));
    if (item?.matches(".questions details, #checksum, #build")) item.open = true;
  }
  revealDetails();
  window.addEventListener("hashchange", revealDetails);

  // 演示的输入只来自页面上写好的四张照片，操作只增减示例列表项和选中状态。
  const photos = [...demo.querySelectorAll(".photos button")];
  const project = demo.querySelector("#project");
  const status = demo.querySelector("#status");
  const messages = status.dataset;
  // 隔离文件名方向，防止阿拉伯语中的标点或扩展名错位。仅用于显示，重名判断保留原文。
  const message = (key, name) => messages[key].replace("{file}", () => "\u2068" + name + "\u2069");
  const copy = demo.querySelector("#copy");
  const move = demo.querySelector("#move");
  const reset = demo.querySelector("#reset");
  const empty = demo.querySelector("#empty");
  const check = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  check.setAttribute("class", "icon");
  check.setAttribute("aria-hidden", "true");
  check.innerHTML = '<use href="#check"/>';
  let selected;

  function selectPhoto(photo) {
    selected = photo;
    for (const button of photos) {
      button.setAttribute("aria-pressed", String(button === selected));
    }
    if (photo) photo.append(check);
    else check.remove();
    copy.disabled = move.disabled = !photo;
    empty.hidden = Boolean(photo);
  }
  for (const photo of photos) {
    photo.addEventListener("click", () => {
      selectPhoto(photo);
      // 有些浏览器点击按钮后不会自动聚焦。让后续按键只交给当前演示区处理。
      photo.focus({ preventScroll: true });
      status.textContent = message("selected", photo.textContent.trim());
    });
  }

  // 跟随原生版的冲突规则：复制产生副本，移动保留两边的同名文件。
  // 列表用 textContent 写入名称，不把展示文本作为路径、脚本或网页标记处理。
  function transfer(moving) {
    if (!selected) return;
    const name = selected.textContent.trim();
    const names = new Set([...project.children].map(item => item.textContent));
    if (moving && names.has(name)) {
      status.textContent = messages.conflict;
      action("demo_conflict");
      return;
    }
    // 保留最后一个扩展名。即使更换演示素材，生成副本名时也不依赖具体的图片格式。
    const dot = name.lastIndexOf(".");
    const stem = dot > 0 ? name.slice(0, dot) : name;
    const extension = dot > 0 ? name.slice(dot) : "";
    let destination = name;
    for (let number = 1; names.has(destination); number++) {
      const suffix = messages.suffix + (number === 1 ? "" : " " + number);
      destination = stem + suffix + extension;
    }

    // 只对示例缩略图执行短暂的跨栏动画，用户选择减少动态效果时直接显示结果。
    const source = selected.querySelector("img");
    const start = source.getBoundingClientRect();
    const row = document.createElement("li");
    const thumbnail = source.cloneNode();
    row.textContent = destination;
    row.dir = "ltr";
    row.prepend(thumbnail);
    row.className = "added";
    project.querySelector(".added")?.classList.remove("added");
    project.append(row);
    project.scrollTop = project.scrollHeight;
    if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      const end = thumbnail.getBoundingClientRect();
      const ghost = source.cloneNode();
      ghost.className = "flying";
      ghost.style.left = start.left + "px";
      ghost.style.top = start.top + "px";
      ghost.style.width = start.width + "px";
      ghost.style.height = start.height + "px";
      document.body.append(ghost);
      const flight = ghost.animate([
        { transform: "none" },
        { transform: `translate(${end.left - start.left}px, ${end.top - start.top}px) scale(${end.width / start.width})` }
      ], { duration: 370, easing: "cubic-bezier(.18,.65,.32,1)" });
      flight.onfinish = flight.oncancel = () => ghost.remove();
    }
    if (moving) {
      // 隐藏当前项后，键盘焦点不能留在消失的按钮或被禁用的命令上。
      const focused = document.activeElement === selected;
      selected.disabled = true;
      selectPhoto(photos.find(photo => !photo.disabled));
      if (!selected) reset.focus({ preventScroll: true });
      else if (focused) selected.focus({ preventScroll: true });
      status.textContent = message("moved", name);
      action("demo_move");
    } else {
      status.textContent = message("copied", destination);
      action("demo_copy");
    }
  }

  copy.addEventListener("click", () => transfer(false));
  move.addEventListener("click", () => transfer(true));
  reset.addEventListener("click", () => {
    // 清除未结束的动画和本轮新增的图片行，保留原始的文件夹和右侧照片节点。
    for (const ghost of document.querySelectorAll(".flying")) ghost.remove();
    for (const row of project.querySelectorAll("li:has(img)")) row.remove();
    for (const photo of photos) photo.disabled = false;
    selectPhoto(photos[0]);
    status.textContent = messages.restored;
    action("demo_reset");
  });
  // 仅焦点位于演示内时接收 F5、F6，避免整页接管浏览器快捷键和组合键。
  demo.addEventListener("keydown", event => {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    if (event.key !== "F5" && event.key !== "F6") return;
    event.preventDefault();
    if (!event.repeat) transfer(event.key === "F6");
  });
  selectPhoto(photos[0]);
})();
