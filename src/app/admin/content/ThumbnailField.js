"use client";

import { useState } from "react";
import { ImageUp } from "lucide-react";
import { createClient } from "@/lib/supabase/client";

// Module thumbnail: upload an image straight from the computer or phone (public 'thumbnails' bucket),
// or paste a link. The URL goes into the module form; "Save module" stores it.
const TYPES = ["image/jpeg", "image/png", "image/webp"];

export default function ThumbnailField({ moduleId, initial = "" }) {
  const [url, setUrl] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(null);

  async function upload(e) {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file) return;
    if (!TYPES.includes(file.type)) return setError("Use a JPG, PNG or WebP image.");
    if (file.size > 5 * 1024 * 1024) return setError("Image must be under 5 MB.");
    setBusy(true); setError(null);
    const ext = file.type.split("/")[1].replace("jpeg", "jpg");
    const path = `${moduleId ?? "new"}/${Date.now()}.${ext}`;
    const supabase = createClient();
    const { error: upErr } = await supabase.storage.from("thumbnails").upload(path, file, { contentType: file.type });
    setBusy(false);
    if (upErr) return setError(`Upload failed: ${upErr.message}`);
    setUrl(supabase.storage.from("thumbnails").getPublicUrl(path).data.publicUrl);
  }

  return (
    <div className="sm:col-span-2">
      <span className="label">Thumbnail</span>
      <div className="flex flex-wrap items-start gap-3">
        {url
          ? <img src={url} alt="" className="aspect-video w-40 rounded-lg border border-border object-cover" />
          : <div className="grid aspect-video w-40 place-items-center rounded-lg border border-dashed border-border text-xs text-muted">No image</div>}
        <div className="min-w-0 flex-1 space-y-2">
          <label className="btn-secondary inline-flex cursor-pointer px-3 py-2">
            <ImageUp className="h-4 w-4" /> {busy ? "Uploading…" : "Upload image"}
            <input type="file" accept={TYPES.join(",")} onChange={upload} disabled={busy} className="sr-only" />
          </label>
          <input name="thumb" value={url} onChange={(e) => setUrl(e.target.value)} className="input" placeholder="…or paste an image link" />
          <span className="block text-xs text-muted">16:9 works best. Click “Save module” after uploading.</span>
          {error && <span role="alert" className="block text-sm text-danger">{error}</span>}
        </div>
      </div>
    </div>
  );
}
