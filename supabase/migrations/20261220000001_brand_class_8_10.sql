-- Brand wording (Chirag 2026-12-12): Beyond Tatva is for Class 8–10 only; say "Class", not "Grades".
-- Data only: rewrites the shown course text. Safe to run more than once.
update public.courses
set description = replace(replace(replace(description, 'Grades 8–10', 'Class 8–10'), 'Grades 8 to 10', 'Class 8 to 10'), 'Grade 8–10', 'Class 8–10'),
    tagline = replace(replace(tagline, 'Grades 8–10', 'Class 8–10'), 'Grades 8 to 10', 'Class 8 to 10'),
    grade = replace(replace(grade, 'Grades 8–10', 'Class 8–10'), 'Grades 8 to 10', 'Class 8 to 10')
where description like '%Grade%' or tagline like '%Grade%' or grade like '%Grade%';
