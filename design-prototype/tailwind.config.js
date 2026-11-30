/** @type {import('tailwindcss').Config} */
module.exports = {
  darkMode: ["class"],
  content: ['./index.html', './src/**/*.{js,ts,jsx,tsx}'],
  theme: {
    extend: {
      colors: {
        acid: { DEFAULT: "#d4f58a", dim: "#a9c96a", deep: "#243313", soft: "#29321c" },
        ink: "#111310",
        panel: "#1a1d18",
        line: "#30352c",
        lav: "#c8b9ed",
        amb: "#e9c17c",
      },
      borderRadius: {
        xl: "calc(var(--radius) + 4px)",
        lg: "var(--radius)",
        md: "calc(var(--radius) - 2px)",
        sm: "calc(var(--radius) - 4px)",
        xs: "calc(var(--radius) - 6px)",
      },
    },
  },
  plugins: [require("tailwindcss-animate")],
}
