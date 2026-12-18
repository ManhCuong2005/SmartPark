export function attachHeader(bar: HTMLElement) {
  let raf = 0;
  const sync = () => {
    raf = 0;
    bar.classList.toggle("scrolled", window.scrollY >= 1);
  };
  const onScroll = () => {
    if (!raf) raf = window.requestAnimationFrame(sync);
  };
  sync();
  window.addEventListener("scroll", onScroll, { passive: true });
  return () => {
    window.removeEventListener("scroll", onScroll);
    if (raf) window.cancelAnimationFrame(raf);
    bar.classList.remove("scrolled");
  };
}
