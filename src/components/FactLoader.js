"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";

// Sources accompany factual entries. The remaining entries are short activities to try.
const FACTS = [
  // EMBL-EBI AlphaFold Protein Structure Database: https://alphafold.ebi.ac.uk/
  ["AlphaFold predicts the shapes of proteins.", "ಆಲ್ಫಾಫೋಲ್ಡ್ ಪ್ರೋಟೀನ್‌ಗಳ ಆಕಾರವನ್ನು ಊಹಿಸುತ್ತದೆ."],
  // MDN, Creating the content: https://developer.mozilla.org/en-US/docs/Learn_web_development/Getting_started/Your_first_website/Creating_the_content
  ["HTML gives a web page its structure.", "HTML ವೆಬ್ ಪುಟಕ್ಕೆ ರಚನೆ ನೀಡುತ್ತದೆ."],
  // MIT Scratch: https://scratch.mit.edu/about
  ["You can use Scratch to make interactive stories.", "ಸ್ಕ್ರ್ಯಾಚ್ ಬಳಸಿ ಸಂವಾದಾತ್ಮಕ ಕಥೆಗಳನ್ನು ರಚಿಸಬಹುದು."],
  ["Explain a new idea in your own words.", "ಹೊಸ ವಿಚಾರವನ್ನು ನಿಮ್ಮ ಮಾತಿನಲ್ಲಿ ವಿವರಿಸಿ."],
  ["Try a quiz question before looking at your notes.", "ಟಿಪ್ಪಣಿ ನೋಡುವ ಮೊದಲು ಪ್ರಶ್ನೆಗೆ ಉತ್ತರಿಸಲು ಪ್ರಯತ್ನಿಸಿ."],
  ["Ask for an example when a word is unfamiliar.", "ಪದ ಅರ್ಥವಾಗದಿದ್ದರೆ ಒಂದು ಉದಾಹರಣೆ ಕೇಳಿ."],
  ["Sketch the idea you are learning.", "ನೀವು ಕಲಿಯುತ್ತಿರುವ ವಿಚಾರವನ್ನು ಚಿತ್ರಿಸಿ."],
  ["Compare an AI answer with your textbook.", "AI ಉತ್ತರವನ್ನು ನಿಮ್ಮ ಪಠ್ಯಪುಸ್ತಕದೊಂದಿಗೆ ಹೋಲಿಸಿ."],
  ["Give your project a name you can find again.", "ಮತ್ತೆ ಸುಲಭವಾಗಿ ಹುಡುಕಲು ನಿಮ್ಮ ಯೋಜನೆಗೆ ಹೆಸರು ಕೊಡಿ."],
  ["Write down a question for your teacher.", "ಶಿಕ್ಷಕರಿಗೆ ಕೇಳಲು ಒಂದು ಪ್ರಶ್ನೆ ಬರೆದಿಡಿ."],
  ["Try describing your idea in Kannada.", "ನಿಮ್ಮ ವಿಚಾರವನ್ನು ಕನ್ನಡದಲ್ಲಿ ವಿವರಿಸಿ ನೋಡಿ."],
  ["Break a big task into smaller steps.", "ದೊಡ್ಡ ಕೆಲಸವನ್ನು ಸಣ್ಣ ಹಂತಗಳಾಗಿ ವಿಂಗಡಿಸಿ."],
  ["Read your prompt aloud before sending it.", "ನಿಮ್ಮ ಸೂಚನೆಯನ್ನು ಕಳುಹಿಸುವ ಮೊದಲು ಗಟ್ಟಿಯಾಗಿ ಓದಿ."],
  ["Tell the AI who will read your story.", "ನಿಮ್ಮ ಕಥೆಯನ್ನು ಯಾರು ಓದುತ್ತಾರೆ ಎಂದು AIಗೆ ತಿಳಿಸಿ."],
  ["Leave personal details out of practice prompts.", "ಅಭ್ಯಾಸದ ಸೂಚನೆಗಳಲ್ಲಿ ವೈಯಕ್ತಿಕ ವಿವರಗಳನ್ನು ಸೇರಿಸಬೇಡಿ."],
  ["Try a different ending for a story you wrote.", "ನೀವು ಬರೆದ ಕಥೆಗೆ ಬೇರೊಂದು ಅಂತ್ಯ ಕೊಡಿ."],
  ["Save a copy before changing a project.", "ಯೋಜನೆಯನ್ನು ಬದಲಾಯಿಸುವ ಮೊದಲು ಒಂದು ಪ್ರತಿ ಉಳಿಸಿ."],
  ["Look for the original source of a claim.", "ಒಂದು ಹೇಳಿಕೆಯ ಮೂಲವನ್ನು ಹುಡುಕಿ."],
  ["Describe a picture to someone who cannot see it.", "ಚಿತ್ರವನ್ನು ನೋಡಲಾಗದವರಿಗೆ ಅದನ್ನು ವಿವರಿಸಿ."],
  ["Test your website on a small screen.", "ನಿಮ್ಮ ವೆಬ್‌ಸೈಟನ್ನು ಸಣ್ಣ ಪರದೆಯಲ್ಲಿ ಪರೀಕ್ಷಿಸಿ."],
];


// inline: fills its box instead of covering the screen. title: replaces "Loading <label>…".
export default function FactLoader({ label = "page", title, inline = false, retry = false }) {
  // Same first fact on the server and in the browser (a random start broke hydration); shuffle after mount.
  const router = useRouter();
  const [slow, setSlow] = useState(0);
  const [kn, setKn] = useState(false);
  const [i, setI] = useState(0);
  useEffect(() => {
    const language = () => setKn(document.documentElement.lang.toLowerCase().split("-")[0] === "kn");
    const observer = new MutationObserver(language);
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ["lang"] });
    const s = setTimeout(() => { language(); setI(Math.floor(Math.random() * FACTS.length)); }, 0);
    const waiting = setTimeout(() => setSlow(1), 4000);
    const delayed = setTimeout(() => setSlow(2), 12000);
    const t = setInterval(() => setI((n) => (n + 1) % FACTS.length), 3500);
    return () => { observer.disconnect(); clearTimeout(s); clearTimeout(waiting); clearTimeout(delayed); clearInterval(t); };
  }, []);
  return (
    <div role="status" aria-live="polite" className={inline ? "grid min-h-80 place-items-center px-4 py-10" : "fixed inset-0 z-[55] grid place-items-center bg-bg/80 px-4 backdrop-blur-sm"}>
      <div className="flex w-full max-w-sm flex-col items-center gap-5 text-center">
        <div className="bt-orbit" aria-hidden="true">
          <span className="bt-ring"><i /></span><span className="bt-ring"><i /></span><span className="bt-ring"><i /></span>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/brand/mark-trim.png" alt="" />
        </div>
        <p className="text-sm font-semibold">{title ?? (kn ? "ಲೋಡ್ ಆಗುತ್ತಿದೆ…" : `Loading ${label}…`)}</p>
        <p key={i} className="bt-fact min-h-16 rounded-2xl border border-border bg-surface px-4 py-3 text-sm text-muted">{FACTS[i][kn ? 1 : 0]}</p>
        {slow > 0 && <p className="text-sm text-muted">{slow === 1
          ? (kn ? "ಲೋಡ್ ಆಗುತ್ತಿದೆ, ಸ್ವಲ್ಪ ಕಾಯಿರಿ…" : "Still loading, almost there…")
          : (kn ? "ಸಂಪರ್ಕ ನಿಧಾನವಾಗಿದೆಯೇ? ಈ ಪುಟವನ್ನು ತೆರೆದಿಡಿ." : "Slow connection? Keep this page open.")}</p>}
        {slow === 2 && retry && <button type="button" className="btn-secondary" onClick={() => router.refresh()}>{kn ? "ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ" : "Retry"}</button>}
      </div>
    </div>
  );
}
