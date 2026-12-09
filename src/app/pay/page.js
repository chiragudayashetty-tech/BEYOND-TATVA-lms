import AuthShell from "@/components/AuthShell";
import AppNoPurchase from "@/components/AppNoPurchase";
import { getCourse } from "@/lib/data";
import GuestPay from "./GuestPay";
import { Lock } from "lucide-react";

export const metadata = { title: "Pay for the course · Beyond Tatva" };
export const dynamic = "force-dynamic"; // payment keys and price read on each request

// Public pay page: phone number → Razorpay → payment saved on that number → normal sign-up with it unlocks the course.
export default async function PayPage({ searchParams }) {
  const sp = await searchParams;
  const paidPhone = /^[6-9]\d{9}$/.test(String(sp?.paid || "")) ? String(sp.paid) : "";
  const paidDelayed = sp?.delayed === "1";
  const paidId = /^pay_[A-Za-z0-9]{6,30}$/.test(String(sp?.id || "")) ? String(sp.id) : "";
  const course = await getCourse();
  return (
    <AuthShell headline={<>One step to<br /><span className="text-[#ffe27a]">start learning AI.</span></>}
      sub="Pay once with UPI or card. Add the student's details after paying.">
      <section className="bt-auth-card bt-rise p-6">
        <h1 className="flex items-center gap-2 text-xl font-semibold"><Lock className="h-5 w-5 text-success" /> Secure checkout</h1>
        <p className="web-only mt-1 text-sm text-muted">No account needed. Fill in the student&apos;s details after paying.</p>
        <AppNoPurchase className="mt-4" />
        <div className="web-only">
          <GuestPay
            title={course.title}
            price={course.price}
            listPrice={course.listPrice}
            enabled={Boolean(process.env.RAZORPAY_KEY_ID && process.env.RAZORPAY_KEY_SECRET)}
            paidPhone={paidPhone}
            paidId={paidId}
            paidDelayed={paidDelayed}
            whatsapp={(process.env.NEXT_PUBLIC_SUPPORT_WHATSAPP || "").replace(/\D/g, "")}
          />
        </div>
      </section>
    </AuthShell>
  );
}
