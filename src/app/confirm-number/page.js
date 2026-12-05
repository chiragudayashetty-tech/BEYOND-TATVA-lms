import { redirect } from "next/navigation";
import { getSession } from "@/lib/supabase/server";
import { safeNext } from "@/lib/safe-next";
import ConfirmNumber from "./ConfirmNumber";

export const metadata = { title: "Confirm your number · Beyond Tatva" };

// Last step after paying on /pay: prove the WhatsApp number with a code so the student can sign in on any phone.
// Optional: the course is already open. Numbers already proven skip straight on.
export default async function Page({ searchParams }) {
  const { next } = await searchParams;
  const to = safeNext(next, "/course");
  const { user, profile } = await getSession();
  if (!user) redirect("/login");
  if (!profile) redirect(`/onboarding?next=${encodeURIComponent(`/confirm-number?next=${to}`)}`);
  if (!user.phone || !user.app_metadata?.phone_unproven) redirect(to);
  return <ConfirmNumber phone={user.phone.replace(/\D/g, "").slice(-10)} next={to} />;
}
