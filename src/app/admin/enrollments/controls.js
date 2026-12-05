"use client";

import { Download } from "lucide-react";
import { useRouter } from "next/navigation";
import { downloadCsv } from "@/lib/csv";

// Empty = every month.
export function MonthPicker({ month }) {
  const router = useRouter();
  return <label className="flex min-h-11 items-center gap-2 text-sm text-muted">Month
    <input aria-label="Choose month" type="month" value={month ?? ""} onChange={(event) => router.push(event.target.value ? `/admin/enrollments?month=${event.target.value}` : "/admin/enrollments")} className="input min-h-11 w-auto" />
  </label>;
}

export function DownloadCsv({ month, rows }) {
  function download() {
    const columns = ["reference", "created_at_ist", "source", "status", "student_name", "email", "phone", "parent_name", "amount_paise", "claimed_by", "matched_by", "method", "upi_id", "payer_phone", "payer_email", "bank", "card", "wallet", "bank_ref"];
    // Names and emails come from the public website: downloadCsv neutralises spreadsheet formulas.
    downloadCsv(`payments-${month || "all"}.csv`, [columns, ...rows.map((row) => [
      row.reference,
      new Date(row.created_at).toLocaleString("en-IN", { timeZone: "Asia/Kolkata" }),
      row.source,
      row.status,
      row.student_name,
      row.email,
      row.phone,
      row.parent_name,
      row.amount_paise,
      row.claimed_by,
      row.matched_by,
      row.pay_details?.method,
      row.pay_details?.vpa,
      row.pay_details?.contact,
      row.pay_details?.email,
      row.pay_details?.bank,
      row.pay_details?.card_network && `${row.pay_details.card_network} ${row.pay_details.card_last4 ?? ""}`.trim(),
      row.pay_details?.wallet,
      row.pay_details?.bank_ref,
    ])]);
  }

  return <button type="button" onClick={download} className="btn-secondary min-h-11 px-3"><Download className="h-4 w-4" /> Download CSV</button>;
}
