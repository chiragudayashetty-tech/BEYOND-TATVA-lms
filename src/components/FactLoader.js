"use client";

import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";

// Interesting, true facts (source in each comment) and a few study tips. No streaks, no FOMO, no made-up numbers.
const FACTS = [
  // Reuters, 2 Feb 2023 ("ChatGPT sets record for fastest-growing user base")
  ["ChatGPT reached about 100 million users in two months after launch.", "ChatGPT ಆರಂಭವಾದ ಎರಡು ತಿಂಗಳಲ್ಲಿ ಸುಮಾರು 10 ಕೋಟಿ ಬಳಕೆದಾರರನ್ನು ತಲುಪಿತು."],
  // alphafold.ebi.ac.uk; nobelprize.org, Chemistry 2024 (Hassabis, Jumper)
  ["AlphaFold has predicted the shapes of over 200 million proteins, and its makers shared the 2024 Nobel Prize in Chemistry.", "ಆಲ್ಫಾಫೋಲ್ಡ್ 20 ಕೋಟಿಗೂ ಹೆಚ್ಚು ಪ್ರೋಟೀನ್‌ಗಳ ಆಕಾರ ಊಹಿಸಿದೆ; ಅದರ ಸೃಷ್ಟಿಕರ್ತರಿಗೆ 2024ರ ರಸಾಯನಶಾಸ್ತ್ರ ನೊಬೆಲ್ ಬಂತು."],
  // Britannica, "R.U.R." (Karel Čapek, 1920)
  ["The word \"robot\" comes from the Czech \"robota\", meaning forced work. It was first used in a 1920 play.", "\"ರೋಬೋಟ್\" ಪದ ಚೆಕ್ ಭಾಷೆಯ \"ರೋಬೋಟಾ\" (ಬಲವಂತದ ಕೆಲಸ) ಪದದಿಂದ ಬಂದಿದೆ. 1920ರ ನಾಟಕದಲ್ಲಿ ಮೊದಲು ಬಳಸಲಾಯಿತು."],
  // deepmind.google, AlphaGo (Lee Sedol match, March 2016)
  ["In 2016 the AI AlphaGo beat Lee Sedol, one of the world's best Go players, 4 games to 1.", "2016ರಲ್ಲಿ AlphaGo ಎಂಬ AI ವಿಶ್ವದ ಶ್ರೇಷ್ಠ ಗೋ ಆಟಗಾರ ಲೀ ಸೆಡೋಲ್ ಅವರನ್ನು 4–1ರಿಂದ ಸೋಲಿಸಿತು."],
  // deepmind.google, AlphaGo ("more possible configurations than atoms in the universe")
  ["The board game Go has more possible positions than there are atoms in the observable universe.", "ಗೋ ಆಟದಲ್ಲಿ ಸಾಧ್ಯವಿರುವ ಸ್ಥಾನಗಳು ಬ್ರಹ್ಮಾಂಡದ ಪರಮಾಣುಗಳಿಗಿಂತ ಹೆಚ್ಚು."],
  // Dartmouth Summer Research Project on AI, proposal dated 31 Aug 1955
  ["The term \"artificial intelligence\" was coined in 1955 for a summer workshop at Dartmouth in 1956.", "\"ಕೃತಕ ಬುದ್ಧಿಮತ್ತೆ\" ಎಂಬ ಪದವನ್ನು 1955ರಲ್ಲಿ, 1956ರ ಡಾರ್ಟ್‌ಮೌತ್ ಕಾರ್ಯಾಗಾರಕ್ಕಾಗಿ ರೂಪಿಸಲಾಯಿತು."],
  // IBM history, "Deep Blue" (May 1997)
  ["In 1997 IBM's Deep Blue computer beat world chess champion Garry Kasparov.", "1997ರಲ್ಲಿ IBMನ ಡೀಪ್ ಬ್ಲೂ ಕಂಪ್ಯೂಟರ್ ಚೆಸ್ ವಿಶ್ವ ಚಾಂಪಿಯನ್ ಗ್ಯಾರಿ ಕಾಸ್ಪರೋವ್ ಅವರನ್ನು ಸೋಲಿಸಿತು."],
  // isro.gov.in, Chandrayaan-3 (landed 23 Aug 2023)
  ["With Chandrayaan-3 in 2023, India became the first country to land near the Moon's south pole.", "2023ರಲ್ಲಿ ಚಂದ್ರಯಾನ-3 ಮೂಲಕ ಚಂದ್ರನ ದಕ್ಷಿಣ ಧ್ರುವದ ಬಳಿ ಇಳಿದ ಮೊದಲ ದೇಶ ಭಾರತ."],
  // Smithsonian National Museum of American History, "First computer bug" (Harvard Mark II, 1947)
  ["The first computer \"bug\" was a real moth, found inside a Harvard computer in 1947.", "ಮೊದಲ ಕಂಪ್ಯೂಟರ್ \"ಬಗ್\" 1947ರಲ್ಲಿ ಹಾರ್ವರ್ಡ್ ಕಂಪ್ಯೂಟರ್‌ನಲ್ಲಿ ಸಿಕ್ಕ ನಿಜವಾದ ಪತಂಗ."],
  // Britannica, "Ada Lovelace" (notes on the Analytical Engine, 1843)
  ["Ada Lovelace wrote what many call the first computer program, in 1843.", "1843ರಲ್ಲಿ ಅಡಾ ಲವ್‌ಲೇಸ್ ಮೊದಲ ಕಂಪ್ಯೂಟರ್ ಪ್ರೋಗ್ರಾಂ ಎನ್ನಲಾಗುವುದನ್ನು ಬರೆದರು."],
  // NPCI UPI product statistics (August 2023: 10.58 billion transactions)
  ["India's UPI handled over 1,000 crore payments in a single month for the first time in August 2023.", "2023ರ ಆಗಸ್ಟ್‌ನಲ್ಲಿ UPI ಮೊದಲ ಬಾರಿಗೆ ಒಂದೇ ತಿಂಗಳಲ್ಲಿ 1,000 ಕೋಟಿಗೂ ಹೆಚ್ಚು ಪಾವತಿಗಳನ್ನು ನಿರ್ವಹಿಸಿತು."],
  // Lam et al., "GraphCast", Science, Nov 2023 (10-day forecast in under a minute)
  ["Google's GraphCast AI can make a 10-day weather forecast in under a minute.", "ಗೂಗಲ್‌ನ GraphCast AI 10 ದಿನಗಳ ಹವಾಮಾನ ಮುನ್ಸೂಚನೆಯನ್ನು ಒಂದು ನಿಮಿಷದೊಳಗೆ ತಯಾರಿಸುತ್ತದೆ."],
  // Apple / Google support pages: Face ID and photo search use on-device machine learning
  ["Your phone's face unlock and photo search use AI that recognises patterns in pictures.", "ನಿಮ್ಮ ಫೋನ್‌ನ ಫೇಸ್ ಅನ್‌ಲಾಕ್ ಮತ್ತು ಫೋಟೋ ಹುಡುಕಾಟ ಚಿತ್ರಗಳ ಮಾದರಿ ಗುರುತಿಸುವ AI ಬಳಸುತ್ತವೆ."],
  // Study tips
  ["AI can sound sure and still be wrong. Check important answers in your textbook.", "AI ಆತ್ಮವಿಶ್ವಾಸದಿಂದ ತಪ್ಪು ಹೇಳಬಹುದು. ಮುಖ್ಯ ಉತ್ತರಗಳನ್ನು ಪಠ್ಯಪುಸ್ತಕದಲ್ಲಿ ಪರೀಕ್ಷಿಸಿ."],
  ["Explain a topic to a friend. It shows you what you haven't understood yet.", "ಸ್ನೇಹಿತನಿಗೆ ವಿಷಯ ವಿವರಿಸಿ. ನಿಮಗೆ ಇನ್ನೂ ಅರ್ಥವಾಗದ್ದು ತಿಳಿಯುತ್ತದೆ."],
  ["Try a quiz question before looking at your notes.", "ಟಿಪ್ಪಣಿ ನೋಡುವ ಮೊದಲು ಪ್ರಶ್ನೆಗೆ ಉತ್ತರಿಸಲು ಪ್ರಯತ್ನಿಸಿ."],
  ["Tell the AI who will read your story. The answer gets better.", "ನಿಮ್ಮ ಕಥೆಯನ್ನು ಯಾರು ಓದುತ್ತಾರೆ ಎಂದು AIಗೆ ತಿಳಿಸಿ. ಉತ್ತರ ಉತ್ತಮವಾಗುತ್ತದೆ."],
  ["Keep personal details out of your prompts.", "ನಿಮ್ಮ ಸೂಚನೆಗಳಲ್ಲಿ ವೈಯಕ್ತಿಕ ವಿವರಗಳನ್ನು ಸೇರಿಸಬೇಡಿ."],
  ["Break a big task into small steps, then ask for help with one step at a time.", "ದೊಡ್ಡ ಕೆಲಸವನ್ನು ಸಣ್ಣ ಹಂತಗಳಾಗಿ ವಿಂಗಡಿಸಿ, ಒಂದೊಂದೇ ಹಂತಕ್ಕೆ ಸಹಾಯ ಕೇಳಿ."],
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
