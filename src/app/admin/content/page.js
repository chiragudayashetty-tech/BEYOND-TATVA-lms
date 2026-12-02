import Shell from "@/components/shell/Shell";
import { PageTitle } from "@/components/ui";
import { getModuleResources, getNewsletters, getStudioCourse } from "@/lib/data";
import { nextFirstSunday } from "@/lib/first-sunday";
import NewsletterManager from "./NewsletterManager";
import { adminPage } from "@/lib/supabase/server";
import ContentEditor from "./ContentEditor";

export const metadata = { title: "Content · Admin · Beyond Tatva" };

export default async function ContentPage() {
  // All reads at once, side by side with the admin check. Admins can read every video link.
  const { course, resources, newsletters, videos } = await adminPage(async (supabase) => {
    const [course, resources, newsletters, { data }] = await Promise.all([
      getStudioCourse(), getModuleResources(), getNewsletters(), supabase.from("lesson_media").select("lesson_id, video_url"),
    ]);
    return { course, resources, newsletters, videos: Object.fromEntries((data ?? []).map((r) => [r.lesson_id, r.video_url])) };
  });
  const next = nextFirstSunday();
  const nextDate = next ? `${next.getFullYear()}-${String(next.getMonth() + 1).padStart(2, "0")}-${String(next.getDate()).padStart(2, "0")}` : "";
  return (
    <Shell roles={["admin"]}>
      <PageTitle title="Content" subtitle="Modules premiere on their date and time. Changes go live as soon as you save." />
      <NewsletterManager issues={newsletters} defaultDate={nextDate} />
      <ContentEditor course={course} videos={videos} resources={resources} />
    </Shell>
  );
}
