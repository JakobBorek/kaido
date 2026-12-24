// The film runs silently by itself. With sound it starts from the beginning.
const player = document.getElementById("player");
const video = player.querySelector("video");
const sound = document.getElementById("sound");
if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
  sound.textContent = "Play the film";
} else {
  // It rests while nobody can see it.
  new IntersectionObserver(([entry]) => {
    if (player.classList.contains("loud")) return;
    if (entry.isIntersecting) video.play().catch(() => {});
    else video.pause();
  }, { threshold: 0.2 }).observe(player);
}
sound.addEventListener("click", () => {
  player.classList.add("loud");
  Object.assign(video, { muted: false, loop: false, controls: true, currentTime: 0 });
  video.play();
});

const copy = document.getElementById("copy");
copy.addEventListener("click", async () => {
  await navigator.clipboard.writeText(document.getElementById("command").textContent);
  copy.textContent = "Copied";
  setTimeout(() => (copy.textContent = "Copy"), 2000);
});
