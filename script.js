document.addEventListener("DOMContentLoaded", () => {
  const toggle = document.getElementById("menuToggle");
  const nav = document.getElementById("navLinks");
  if (toggle && nav) toggle.addEventListener("click", () => nav.classList.toggle("open"));

  document.querySelectorAll("form[data-confirm]").forEach(form => {
    form.addEventListener("submit", event => {
      if (!window.confirm(form.dataset.confirm || "Apakah Anda yakin?")) event.preventDefault();
    });
  });

  document.querySelectorAll(".alert").forEach(alert => {
    window.setTimeout(() => {
      alert.classList.add("fade-out");
      window.setTimeout(() => alert.remove(), 450);
    }, 4500);
  });
});
