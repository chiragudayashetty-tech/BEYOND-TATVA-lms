// Supabase returns at most 1,000 rows per request, and a longer list is cut without an error. For Studio
// lists that can grow past that, page through until the last page. `query(from, to)` must return a
// Supabase query with .range(from, to) applied and a stable order (e.g. .order("id")).
export async function fetchAll(query, pageSize = 1000) {
  const rows = [];
  for (let from = 0; ; from += pageSize) {
    const { data, error } = await query(from, from + pageSize - 1);
    if (error) return { data: rows, error };
    rows.push(...(data ?? []));
    if (!data || data.length < pageSize) return { data: rows, error: null };
  }
}
