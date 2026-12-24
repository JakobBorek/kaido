// The little Mac acts out what somebody picks. Everything here is for show: nothing listens, nothing is sent.
const mac = document.getElementById("mac");
const stage = mac.querySelector(".stage");
const heard = document.getElementById("heard");
const pointer = document.getElementById("pointer");
const buttons = [...document.querySelectorAll("#say button")];
const isCalm = matchMedia("(prefers-reduced-motion: reduce)").matches;
const $ = (selector) => stage.querySelector(selector);

let scale = 1;
const fit = () => {
  scale = mac.clientWidth / stage.offsetWidth;
  stage.style.transform = `scale(${scale})`;
};
fit();
new ResizeObserver(fit).observe(mac);

// A newer scene ends the one before it, wherever it is.
let run = 0;
class Over extends Error {}
const wait = (ms) => {
  const mine = run;
  return new Promise((done, stop) => setTimeout(() => (mine === run ? done() : stop(new Over())), isCalm ? 0 : ms));
};

async function hear(text) {
  heard.classList.remove("done");
  heard.textContent = "…";
  await wait(350);
  const words = text.split(" ");
  for (let count = 1; count <= words.length; count++) {
    heard.textContent = words.slice(0, count).join(" ");
    await wait(130);
  }
  await wait(380);
}

function done(text) {
  heard.classList.add("done");
  heard.textContent = text;
}

async function click(element, x = 0.5) {
  const box = element.getBoundingClientRect();
  const from = stage.getBoundingClientRect();
  pointer.classList.add("on");
  pointer.style.setProperty("--x", `${(box.left - from.left + box.width * x) / scale}px`);
  pointer.style.setProperty("--y", `${(box.top - from.top + box.height * 0.5) / scale}px`);
  await wait(800);
  pointer.classList.add("down");
  await wait(130);
  pointer.classList.remove("down");
}

async function type(element, text, pace = 26) {
  for (let end = 1; end <= text.length; end++) {
    element.textContent = text.slice(0, end);
    if (!isCalm) await wait(pace);
  }
}

const scenes = {
  async anna() {
    const field = $(".anna .write span");
    await click(field, 0.2);
    field.classList.add("on");
    await type(field, "Running ten minutes late, sorry!");
    await click($(".anna .write b"));
    field.classList.remove("on");
    field.textContent = "";
    $(".anna .new").classList.add("on");
    done("Sent to Anna");
  },
  async mail() {
    const [stiff, own] = [$(".mail .stiff"), $(".mail .own")];
    await click($(".mail .letter"), 0.1);
    await type(stiff.firstElementChild, "Dear Anna, I would like to express my sincere gratitude for the pleasant dinner.", 12);
    await wait(250);
    stiff.classList.add("struck");
    await wait(850);
    stiff.classList.add("gone");
    await wait(300);
    await type(own, "hey Anna!! dinner was SO good, thank you. next time I’m cooking, no arguing :)", 24);
    done("Written like you");
  },
  async export() {
    $(".export .ink").classList.add("on");
    await wait(2100);
  },
  async solve() {
    for (const part of stage.querySelectorAll(".pencil > *")) {
      part.classList.add("on");
      await wait(230);
    }
    done("One and a quarter");
  },
  async ship() {
    const [sky, sea] = stage.querySelectorAll(".picture img");
    await wait(300);
    sky.classList.add("on");
    await wait(1300);
    sea.classList.add("on");
    await wait(1500);
    done("Here’s your ship");
  },
};

function clear() {
  stage.querySelectorAll(".ink, .pencil > *, .picture img, .new, .write span").forEach((part) => part.classList.remove("on"));
  $(".write span").textContent = "";
  $(".mail .stiff").classList.remove("struck", "gone");
  $(".mail .stiff span").textContent = "";
  $(".mail .own").textContent = "";
  pointer.classList.remove("on", "down");
  pointer.style.removeProperty("--x");
  pointer.style.removeProperty("--y");
}

async function play(name) {
  run += 1;
  clear();
  buttons.forEach((button) => button.setAttribute("aria-pressed", button.dataset.scene === name));
  stage.querySelectorAll(".scene").forEach((scene) => scene.classList.toggle("on", scene.classList.contains(name)));
  try {
    await hear(buttons.find((button) => button.dataset.scene === name).textContent);
    await scenes[name]();
    if (isCalm) return;
    await wait(3400);
    const next = (buttons.findIndex((button) => button.dataset.scene === name) + 1) % buttons.length;
    play(buttons[next].dataset.scene);
  } catch (error) {
    if (!(error instanceof Over)) throw error;
  }
}

buttons.forEach((button) => button.addEventListener("click", () => play(button.dataset.scene)));

// It rests while nobody can see it.
let isPlaying = false;
new IntersectionObserver(([entry]) => {
  if (entry.isIntersecting && !isPlaying) {
    isPlaying = true;
    play(buttons.find((button) => button.getAttribute("aria-pressed") === "true").dataset.scene);
  } else if (!entry.isIntersecting && isPlaying) {
    isPlaying = false;
    run += 1;
  }
}, { threshold: 0.15 }).observe(mac);

// The film
const player = document.getElementById("player");
const video = player.querySelector("video");
player.querySelector(".play").addEventListener("click", () => {
  player.classList.add("playing");
  video.controls = true;
  video.play();
});
video.addEventListener("ended", () => {
  player.classList.remove("playing");
  video.controls = false;
  video.load();
});

// Bars that take as long as the real thing did
const speed = document.getElementById("speed");
const race = () => {
  speed.classList.remove("running", "waiting");
  void speed.offsetWidth;
  speed.classList.add("running");
};
if (isCalm) speed.classList.remove("waiting");
else
  new IntersectionObserver(([entry], observer) => {
    if (!entry.isIntersecting) return;
    observer.disconnect();
    race();
  }, { threshold: 0.4 }).observe(speed);
document.getElementById("again").addEventListener("click", race);

const copy = document.getElementById("copy");
copy.addEventListener("click", async () => {
  await navigator.clipboard.writeText(document.getElementById("command").textContent);
  copy.textContent = "Copied";
  setTimeout(() => (copy.textContent = "Copy"), 2000);
});
