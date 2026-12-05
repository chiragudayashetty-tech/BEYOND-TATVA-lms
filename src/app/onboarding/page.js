import { loginLabel } from "@/lib/login-id";
import { redirect } from "next/navigation";
import { getSession, homeFor } from "@/lib/supabase/server";
import OnboardingChat from "./OnboardingChat";
import { safeNext } from "@/lib/safe-next";
import { hasPendingPurchase, provenLoginPhone } from "@/lib/pending-purchase";

export const metadata = { title: "Set up your account · Beyond Tatva" };

export default async function Onboarding({ searchParams }) {
  const { next } = await searchParams;
  const back = safeNext(next, null);
  const { user, profile } = await getSession();
  if (!user) redirect("/login");
  if (profile) redirect(back ?? homeFor(profile.role));
  // Paid on /pay before signing up: say so, so the parent finishes the details instead of paying again.
  const paid = Boolean(user.app_metadata?.guest_payment) || await hasPendingPurchase(user.email, provenLoginPhone(user)).catch(() => false);
  return <OnboardingChat paid={paid} defaultName={user.user_metadata?.full_name ?? ""} next={back} signedInAs={loginLabel(user)} loginPhone={user.phone || ""} />;
}
