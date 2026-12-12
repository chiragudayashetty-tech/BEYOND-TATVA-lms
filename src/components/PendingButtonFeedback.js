"use client";

import { usePathname } from "next/navigation";
import { useEffect } from "react";

// Watch only the activated control. Forms often disable every sibling during one save.
export default function PendingButtonFeedback() {
  const pathname = usePathname();
  useEffect(() => {
    const watched = new Map();
    function watch(button) {
      if (!button || watched.has(button) || button.disabled) return;
      const width = button.getBoundingClientRect().width;
      let pending = false;
      function clear() {
        observer.disconnect();
        clearTimeout(timer);
        watched.delete(button);
        button.classList.remove("bt-pending-button", "bt-pending-relative");
        button.style.removeProperty("--bt-button-width");
      }
      function update() {
        if (button.disabled || button.getAttribute("aria-busy") === "true" || (button.tagName === "LABEL" && getComputedStyle(button).pointerEvents === "none")) {
          if (pending) return;
          pending = true;
          clearTimeout(timer);
          button.style.setProperty("--bt-button-width", width + "px");
          button.classList.toggle("bt-pending-relative", getComputedStyle(button).position === "static");
          button.classList.add("bt-pending-button");
        } else if (pending) clear();
      }
      const observer = new MutationObserver(update);
      observer.observe(button, { attributes: true, attributeFilter: button.tagName === "LABEL" ? ["class", "aria-busy"] : ["disabled", "aria-busy"] });
      const timer = setTimeout(clear, 1000);
      watched.set(button, clear);
    }
    function click(e) {
      for (const [node, clear] of watched) if (!node.isConnected) clear();
      watch(e.target.closest?.("button"));
    }
    function fileChange(e) {
      if (e.target.matches?.('input[type="file"]') && e.target.files.length) watch(e.target.closest("label"));
    }
    function submit(e) { watch(e.submitter); }
    document.addEventListener("click", click, true);
    document.addEventListener("change", fileChange, true);
    document.addEventListener("submit", submit, true);
    return () => {
      document.removeEventListener("click", click, true);
      document.removeEventListener("change", fileChange, true);
      document.removeEventListener("submit", submit, true);
      for (const clear of watched.values()) clear();
    };
  }, [pathname]);
  return null;
}
