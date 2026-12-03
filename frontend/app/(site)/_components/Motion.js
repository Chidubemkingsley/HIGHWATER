"use client";
import { useEffect } from "react";

export default function Motion() {
  useEffect(() => {
    const io = new IntersectionObserver(
      (entries) => entries.forEach((e) => { if (e.isIntersecting) { e.target.dataset.shown = ""; io.unobserve(e.target); } }),
      { threshold: 0.07 }
    );
    document.querySelectorAll("[data-reveal]").forEach((el) => io.observe(el));
    return () => io.disconnect();
  }, []);
  return null;
}
