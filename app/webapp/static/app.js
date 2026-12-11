// Glue between Telegram's WebApp runtime and htmx: every request carries the signed
// init data, the native back button follows the current screen, toasts get haptics.
(function () {
  const tg = window.Telegram && window.Telegram.WebApp;
  const initData = (tg && tg.initData) || new URLSearchParams(
    window.location.hash.slice(1)
  ).get("tgWebAppData") || "";
  const view = document.getElementById("view");
  let starting = true;
  let startupTimer;

  function startupError(message, retry = true) {
    clearTimeout(startupTimer);
    startupTimer = undefined;
    view.replaceChildren();
    const panel = document.createElement("div");
    panel.className = "loader";
    panel.setAttribute("role", "alert");
    const label = document.createElement("p");
    label.textContent = message;
    panel.appendChild(label);
    if (retry) {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = "Повторить";
      button.addEventListener("click", () => window.location.reload());
      panel.appendChild(button);
    }
    view.appendChild(panel);
  }

  // Notify Telegram even if its SDK could not initialize. Authorization is still
  // verified by the backend; the URL fragment is never treated as trusted identity.
  try {
    if (tg) {
      tg.ready();
      tg.expand();
    } else if (window.TelegramWebviewProxy) {
      window.TelegramWebviewProxy.postEvent("web_app_ready", "{}");
    }
  } catch (error) {
    console.warn("Telegram bridge unavailable", error);
  }

  if (!window.htmx) {
    startupError("Не удалось загрузить интерфейс. Проверьте подключение.");
    return;
  }
  if (!initData) {
    startupError("Откройте приложение через кнопку в Telegram.", false);
    return;
  }

  if (tg) {
    tg.BackButton?.onClick(() => {
      const back = document.querySelector("#view [data-back]");
      if (back) htmx.ajax("GET", back.dataset.back, "#view");
    });
  }

  // hx-confirm through Telegram's own dialog: a plain window.confirm may not show up
  // inside the Mini App webview.
  document.body.addEventListener("htmx:confirm", (event) => {
    if (!event.detail.question || !tg || !tg.showConfirm) return;
    event.preventDefault();
    tg.showConfirm(event.detail.question, (ok) => ok && event.detail.issueRequest(true));
  });

  document.body.addEventListener("htmx:configRequest", (event) => {
    event.detail.headers["X-Telegram-Init-Data"] = initData;
  });

  document.body.addEventListener("htmx:afterSwap", (event) => {
    if (event.detail.target.id !== "view") return;
    window.scrollTo({ top: 0 });
    const back = document.querySelector("#view [data-back]");
    if (tg && tg.BackButton) back ? tg.BackButton.show() : tg.BackButton.hide();
    starting = false;
    clearTimeout(startupTimer);
    if (window.showCarSplash) window.showCarSplash();
  });

  document.body.addEventListener("htmx:responseError", (event) => {
    let text = "Не получилось, попробуйте ещё раз";
    try {
      text = JSON.parse(event.detail.xhr.responseText).detail || text;
    } catch (_) { /* not a JSON error body */ }
    if (starting) startupError(text);
    else showToast(text, "error");
  });

  ["htmx:sendError", "htmx:timeout"].forEach((name) => {
    document.body.addEventListener(name, () => {
      if (starting) startupError("Сервер не отвечает. Попробуйте ещё раз.");
      else showToast("Сервер не отвечает. Попробуйте ещё раз.", "error");
    });
  });

  document.body.addEventListener("toast", (event) => showToast(event.detail.value, "success"));
  document.body.addEventListener("toastError", (event) => showToast(event.detail.value, "error"));

  let timer;
  function showToast(text, kind) {
    const el = document.getElementById("toast");
    el.textContent = text;
    el.classList.toggle("error", kind === "error");
    el.classList.add("show");
    clearTimeout(timer);
    timer = setTimeout(() => el.classList.remove("show"), kind === "error" ? 6000 : 2600);
    if (tg && tg.HapticFeedback) tg.HapticFeedback.notificationOccurred(kind);
  }

  document.addEventListener("click", (event) => {
    if (tg && tg.HapticFeedback && event.target.closest("a, button, label")) {
      tg.HapticFeedback.selectionChanged();
    }
  });

  startupTimer = setTimeout(() => {
    if (starting) startupError("Не удалось загрузить данные. Попробуйте ещё раз.");
  }, 25000);
  Promise.resolve(htmx.ajax("GET", "/app/home", "#view")).catch(() => {
    if (starting && startupTimer) startupError("Ошибка загрузки. Попробуйте ещё раз.");
  });
})();
