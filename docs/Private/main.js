"use strict";
(() => {
  const endpoint =
    "https://yeiqsoxrqasxohgxokhw.supabase.co/functions/v1/justsay-company-download";
  const form = document.querySelector("#download-form");
  if (form.hidden) return;
  const input = document.querySelector("#access-key");
  const visibility = document.querySelector("#visibility");
  const submit = document.querySelector("#submit");
  const label = document.querySelector("#button-label");
  const status = document.querySelector("#status");
  let busy = false;
  let blockedUntil = 0;
  let cooldown;

  function message(text, state = "") {
    status.textContent = text;
    status.dataset.state = state;
  }
  function retryDelay(value) {
    if (!value) return 60;
    const seconds = /^\d+$/.test(value.trim())
      ? Number(value)
      : (Date.parse(value) - Date.now()) / 1000;
    return Number.isFinite(seconds) ? Math.max(1, Math.ceil(seconds)) : 60;
  }
  function refreshCooldown() {
    const remaining = Math.max(
      0,
      Math.ceil((blockedUntil - Date.now()) / 1000),
    );
    if (remaining) {
      submit.disabled = true;
      label.textContent = `Try again in ${remaining}s`;
    } else {
      clearInterval(cooldown);
      submit.disabled = busy;
      if (!busy) label.textContent = "Download Company edition";
    }
  }
  visibility.addEventListener("click", () => {
    const show = input.type === "password";
    input.type = show ? "text" : "password";
    visibility.textContent = show ? "Hide" : "Show";
    visibility.setAttribute(
      "aria-label",
      show ? "Hide access key" : "Show access key",
    );
    visibility.setAttribute("aria-pressed", String(show));
  });
  input.addEventListener("input", () => input.removeAttribute("aria-invalid"));

  // Never persist, log, or put credentials in a URL. Error bodies are not
  // displayed: a failed chunk can be JSON, text, or binary, not a disk image.
  async function post(payload) {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 120000);
    try {
      const response = await fetch(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
        credentials: "omit",
        cache: "no-store",
        referrerPolicy: "no-referrer",
        signal: controller.signal,
      });
      if (!response.ok) {
        // Do not trust or expose a server error payload, including binary ones.
        if (response.body) await response.body.cancel();
        const error = new Error("Download request failed");
        error.status = response.status;
        error.retryAfter = response.headers.get("Retry-After");
        throw error;
      }
      // Read while the timeout remains active, not just until headers arrive.
      return { response, bytes: await response.arrayBuffer() };
    } finally {
      clearTimeout(timeout);
    }
  }

  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    if (busy || Date.now() < blockedUntil || !form.reportValidity()) return;
    if (!input.value.trim()) {
      input.setAttribute("aria-invalid", "true");
      message("Enter your Company access key to continue.", "error");
      input.focus();
      return;
    }
    busy = true;
    submit.disabled = true;
    input.disabled = true;
    visibility.disabled = true;
    form.setAttribute("aria-busy", "true");
    label.textContent = "Preparing your download…";
    message("Checking access. Keep this page open.");
    let ticket;
    const chunks = [];
    try {
      let authorization;
      try {
        authorization = await post({ key: input.value });
      } finally {
        input.value = "";
        input.type = "password";
        visibility.textContent = "Show";
        visibility.setAttribute("aria-label", "Show access key");
        visibility.setAttribute("aria-pressed", "false");
      }
      const metadata = JSON.parse(
        new TextDecoder().decode(authorization.bytes),
      );
      if (
        typeof metadata.ticket !== "string" ||
        !metadata.ticket ||
        !Number.isSafeInteger(metadata.parts) ||
        metadata.parts < 1 ||
        !Number.isSafeInteger(metadata.size) ||
        metadata.size < 1
      ) {
        throw new Error("Invalid download metadata");
      }
      ticket = metadata.ticket;
      metadata.ticket = null;
      authorization = null;
      let received = 0;
      for (let part = 0; part < metadata.parts; part += 1) {
        label.textContent = `Downloading part ${part + 1} of ${metadata.parts}…`;
        message(
          `Keep this page open. ${Math.floor((received / metadata.size) * 100)}% received.`,
        );
        const { response, bytes } = await post({ ticket, part });
        const type = (response.headers.get("Content-Type") || "").toLowerCase();
        if (
          type.includes("json") ||
          type.startsWith("text/") ||
          bytes.byteLength === 0
        ) {
          throw new Error("Unexpected chunk response");
        }
        received += bytes.byteLength;
        if (received > metadata.size) throw new Error("Download size mismatch");
        chunks.push(bytes);
      }
      const blob = new Blob(chunks, { type: "application/x-apple-diskimage" });
      if (received !== metadata.size || blob.size !== metadata.size)
        throw new Error("Download size mismatch");
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = "JustSay-Company.dmg";
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 60000);
      message(
        "Your download is ready! Check your browser’s downloads for JustSay-Company.dmg.",
        "success",
      );
    } catch (error) {
      if (error.status === 401) {
        input.setAttribute("aria-invalid", "true");
        message(
          "That key wasn’t accepted, or your download session expired. Re-enter your team’s current key and try again.",
          "error",
        );
      } else if (error.status === 429) {
        const delay = retryDelay(error.retryAfter);
        blockedUntil = Date.now() + delay * 1000;
        message(
          `A few too many requests. Please wait ${delay} seconds, then re-enter your key and try again.`,
          "error",
        );
        clearInterval(cooldown);
        cooldown = setInterval(refreshCooldown, 1000);
      } else if (error.status === 503) {
        message(
          "The download desk is taking a short break. Please try again a little later.",
          "error",
        );
      } else if (error.name === "AbortError") {
        message(
          "The download took too long. Check your connection, then re-enter your key to try again.",
          "error",
        );
      } else {
        message(
          "We couldn’t finish the download. Check your connection, then re-enter your key and try again. No incomplete file was saved.",
          "error",
        );
      }
    } finally {
      ticket = null;
      chunks.length = 0;
      busy = false;
      input.value = "";
      input.disabled = false;
      visibility.disabled = false;
      form.removeAttribute("aria-busy");
      refreshCooldown();
      input.focus();
    }
  });
  // Fail closed if JavaScript is unavailable or initialization fails.
  submit.disabled = false;
})();