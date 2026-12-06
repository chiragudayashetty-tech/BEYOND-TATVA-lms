-- "Enrolled — Payment confirmation" and "Enrolled — Course guide" started on payment_success, but their audience
-- ("Enrolled") needs course access, which is often granted minutes later (when the account is linked). They were
-- skipped as "Not in the audience: no course access" (Samruddhi S, 6 Dec 2026). Start them on paid_access instead:
-- it fires exactly when access is granted and always carries the student. The rules' event cursor is already past
-- every existing event, so nothing old is re-sent.
update public.automation_rules set event_kind = 'paid_access'
where key in ('v3_581133a2ce', 'v3_81f5691373') and event_kind = 'payment_success';
