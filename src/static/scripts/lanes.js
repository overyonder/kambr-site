// Each input has one alternate value on the other side of the mask.
// Zero is a valid input, so give it a negative alternative as well.
const controls = document.querySelector(".lane-controls");
const lanes = document.querySelectorAll(".lane");
const reset = controls.querySelector("button");
const restore = [];
const mask = document.getElementById("lane-mask");

function showMask() {
  const bits = Array.from(lanes, lane => lane.classList.contains("masked") ? "0" : "1");
  mask.value = "#valid  " + bits.join(" ");
}

lanes.forEach((lane, index) => {
  const input = lane.querySelector("button");
  const operation = lane.querySelector("span");
  const result = lane.querySelector("output");
  const initial = Number(input.textContent.replace("−", "-"));
  const alternate = initial === 0 ? -64 : -initial;

  function show(value) {
    const active = value >= 0;
    const root = active ? Math.sqrt(value) : 0;
    lane.classList.toggle("masked", !active);
    input.textContent = String(value).replace("-", "−");
    input.setAttribute("aria-label",
      `Lane ${index + 1}, input ${value}, ${active ? "active" : "masked"}, result ${root}`);
    operation.textContent = active ? "√" : "–";
    result.value = root;
  }

  let switched = false;
  input.disabled = false;
  input.addEventListener("click", () => {
    switched = !switched;
    show(switched ? alternate : initial);
    showMask();
  });
  restore.push(() => {
    switched = false;
    show(initial);
  });
});

function resetAll() {
  restore.forEach(resetLane => resetLane());
  showMask();
}
reset.addEventListener("click", resetAll);
resetAll();
controls.hidden = false;
