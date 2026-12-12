export default function manifest() {
  return {
    name: "Beyond Tatva",
    short_name: "Beyond Tatva",
    description: "AI courses for school students: video lessons, quizzes, assignments and a certificate.",
    lang: "en-IN",
    categories: ["education"],
    orientation: "any",
    start_url: "/",
    id: "/",
    display: "standalone",
    background_color: "#000000",
    theme_color: "#4f46e5",
    icons: [
      { src: "/icons/icon-192.png", sizes: "192x192", type: "image/png" },
      { src: "/icons/icon-512.png", sizes: "512x512", type: "image/png" },
      { src: "/icons/icon-maskable-192.png", sizes: "192x192", type: "image/png", purpose: "maskable" },
      { src: "/icons/icon-maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
  };
}
