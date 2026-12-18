import { gsap } from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";

gsap.registerPlugin(ScrollTrigger);

export function attachHeader(bar: HTMLElement) {
  const trigger = ScrollTrigger.create({
    start: 1,
    end: () => Number.MAX_SAFE_INTEGER,
    toggleClass: { targets: bar, className: "scrolled" },
  });
  return () => {
    trigger.kill();
    bar.classList.remove("scrolled");
  };
}
