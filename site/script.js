// The film waits with its title until somebody wants it, and then it has sound.
const player = document.getElementById("player");
const film = player.querySelector("video");
document.getElementById("play").addEventListener("click", () => {
  player.classList.add("loud");
  film.controls = true;
  film.play();
});
film.addEventListener("ended", () => {
  player.classList.remove("loud");
  film.controls = false;
  film.load();
});

// The small ones run while they're on the screen.
const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
if (!still) {
  const seen = new IntersectionObserver((entries) => {
    for (const { target, isIntersecting } of entries) {
      if (isIntersecting) target.play().catch(() => {});
      else target.pause();
    }
  }, { threshold: 0.25 });
  for (const clip of document.querySelectorAll(".tile video")) seen.observe(clip);
  // A second copy follows the first, so the belt never ends.
  for (const belt of document.querySelectorAll(".belt")) {
    const first = belt.firstElementChild;
    // An even number, because it moves by half of itself.
    const copies = first.offsetWidth < innerWidth ? 3 : 1;
    for (let made = 0; made < copies; made += 1) {
      const next = first.cloneNode(true);
      next.setAttribute("aria-hidden", "true");
      belt.append(next);
    }
  }
}

const copy = document.getElementById("copy");
copy.addEventListener("click", async () => {
  await navigator.clipboard.writeText(document.getElementById("command").textContent);
  copy.textContent = "Copied";
  setTimeout(() => (copy.textContent = "Copy"), 2000);
});
