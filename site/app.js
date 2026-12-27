"use strict";

// Les textes sont dans le HTML : la page reste lisible sans JavaScript et ce fichier sert aux deux langues.
document.documentElement.classList.add("js");

/** Relie un groupe de boutons à une action, et active le bouton déjà marqué. */
function choices(group, apply) {
  const buttons = [...group.querySelectorAll("button")];
  const select = (active) => {
    for (const button of buttons) button.setAttribute("aria-pressed", String(button === active));
    apply(active.value);
  };
  for (const button of buttons) button.addEventListener("click", () => select(button));
  group.hidden = false;
  select(buttons.find((button) => button.getAttribute("aria-pressed") === "true"));
}

const access = document.getElementById("access");
choices(document.getElementById("modes"), (mode) => {
  access.dataset.mode = mode;
  for (const row of access.children) row.className = row.dataset[mode];
});

const cases = document.querySelectorAll("[data-case]");
choices(document.getElementById("cases"), (name) => {
  for (const item of cases) item.classList.toggle("shown", item.dataset.case === name);
});

const { copy, copied, refused } = document.body.dataset;
for (const command of document.querySelectorAll(".command")) {
  const button = document.createElement("button");
  button.type = "button";
  button.textContent = copy;
  button.addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText(command.querySelector("pre").textContent);
      button.textContent = copied;
    } catch {
      button.textContent = refused;
    }
    setTimeout(() => { button.textContent = copy; }, 1500);
  });
  command.append(button);
}
