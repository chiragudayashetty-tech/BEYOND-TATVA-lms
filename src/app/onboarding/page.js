import { loginLabel } from "@/lib/login-id";
import { redirect } from "next/navigation";
import { getSession, homeFor } from "@/lib/supabase/server";
import SignupStart from "./SignupStart";
import { safeNext } from "@/lib/safe-next";
import { hasPendingPurchase, provenLoginPhone } from "@/lib/pending-purchase";
import { leadMatches } from "@/lib/lead-match";

export const metadata = { title: "Set up your account · Beyond Tatva" };

export default async function Onboarding({ searchParams }) {
  const { next } = await searchParams;
  const back = safeNext(next, null);
  const { user, profile } = await getSession();
  if (!user) redirect("/login");
  if (profile) redirect(back ?? homeFor(profile.role));
  // Paid on /pay before signing up: say so, so the parent finishes the details instead of paying again.
  const paid = Boolean(user.app_metadata?.guest_payment) || await hasPendingPurchase(user.email, provenLoginPhone(user)).catch(() => false);
  // Workshop / website leads on this number: "Is this the student?" (src/lib/lead-match.js).
  const { leads: matches } = await leadMatches(user).catch(() => ({ leads: [] }));
  return <SignupStart accountId={user.id} paid={paid} matches={matches} defaultName={user.user_metadata?.full_name ?? ""} next={back} signedInAs={loginLabel(user)} loginPhone={user.phone || ""} />;
}
