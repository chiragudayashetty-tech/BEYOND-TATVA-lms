import { StudioLink } from "@/components/shell/NavLinks";

const TABS = [
  ["overview", "Overview", "/admin/analytics"],
  ["modules", "Modules", "/admin/analytics/modules"],
  ["students", "Students", "/admin/analytics/students"],
  ["schools", "Schools", "/admin/analytics/schools"],
  ["leaderboard", "Leaderboard", "/admin/analytics/leaderboard"],
  ["live", "Live tracking", "/admin/analytics/live"],
];

// The same tabs on every Analytics page. The date range follows along where a page uses one.
export default function AnalyticsNav({ active, days }) {
  return (
    <nav aria-label="Analytics" className="-mx-4 mb-5 overflow-x-auto px-4 sm:mx-0 sm:px-0">
      <ul className="flex w-max gap-1 rounded-xl border border-border bg-surface p-1">
        {TABS.map(([key, label, href]) => (
          <li key={key}>
            <StudioLink href={days && ["overview", "students", "schools"].includes(key) ? `${href}?days=${days}` : href}
              aria-current={active === key ? "page" : undefined}
              className={`inline-flex min-h-11 items-center whitespace-nowrap rounded-lg px-3.5 text-sm font-medium transition ${active === key ? "bg-primary-soft text-primary" : "text-muted hover:bg-surface-2 hover:text-fg"}`}>
              {label}
            </StudioLink>
          </li>
        ))}
      </ul>
    </nav>
  );
}

// "Last 7 / 30 / 90 days" pills (links, so the range is in the address and survives a refresh).
export function RangePills({ value, options, href, label = "Date range", suffix = " days", format = (option) => `${option}${suffix}` }) {
  return (
    <div className="flex min-h-11 items-center gap-1 rounded-xl border border-border bg-surface p-1" role="group" aria-label={label}>
      {options.map((option) => (
        <StudioLink key={option} href={href(option)} aria-current={value === option ? "page" : undefined}
          className={`inline-flex min-h-11 items-center rounded-lg px-3 text-sm font-medium ${value === option ? "bg-primary-soft text-primary" : "text-muted hover:bg-surface-2"}`}>
          {format(option)}
        </StudioLink>
      ))}
    </div>
  );
}
