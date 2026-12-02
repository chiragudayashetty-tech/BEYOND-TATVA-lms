// learn.beyondtatva.in is the student app. Every page carries noindex (root layout), so brand and
// course searches land on the marketing site, www.beyondtatva.in. Crawling stays allowed so Google
// can see that noindex; a robots.txt block would leave bare URLs in results instead.
export default function robots() {
  return { rules: [{ userAgent: "*", allow: "/" }] };
}
