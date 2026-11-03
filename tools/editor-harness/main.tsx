import "../src/app/globals.css";
import { StrictMode, useState } from "react";
import { createRoot } from "react-dom/client";
import { NextIntlClientProvider } from "next-intl";
import { TooltipProvider } from "@/components/ui/tooltip";
import { Timeline } from "@/components/editor/timeline";
import type { EditDocument } from "@/lib/editor/document";
import { mappedWords } from "@/lib/editor/document";
import editor from "../messages/en/editor.json";
import draft from "./draft.json";
import assetJson from "./asset.json";

const log = (s: string) => { const el = document.getElementById("log")!; el.textContent = s + "\n" + el.textContent; };
for (const type of ["pointerdown", "pointermove", "pointerup", "gotpointercapture", "lostpointercapture", "pointercancel"])
  window.addEventListener(type, (e) => { const p = e as PointerEvent; if (type === "pointermove" && !p.buttons) return; const t = e.target as HTMLElement; log(`${type} x=${p.clientX} b=${p.buttons} target=${t.tagName}.${t.getAttribute("role") ?? ""}${t.getAttribute("aria-label") ?? ""}`); }, true);

function App() {
  const [doc, setDoc] = useState<EditDocument>((draft as { document: EditDocument }).document);
  const [zoom, setZoom] = useState(1);
  const asset = { ...assetJson, basis: "clean.mp4", draft, original: draft.document, jobs: [] } as never;
  (window as never as { lines: () => unknown }).lines = () => mappedWords(doc).map(w => [w.text, +w.start.toFixed(2), +w.end.toFixed(2)]);
  return (
    <div style={{ height: 300 }}>
      <Timeline doc={doc} asset={asset} endpoint="/x" currentTime={0} onTextDraft={() => {}} index={0} select={() => {}} pause={() => {}} seek={() => {}}
        update={(change) => setDoc((d) => { const n = change(d); log("update " + JSON.stringify(mappedWords(n).map(w => [w.text, +w.start.toFixed(2), +w.end.toFixed(2)]).slice(0, 8))); return n; })}
        brollId={null} selectBroll={() => {}} zoom={zoom} setZoom={setZoom} />
    </div>
  );
}
createRoot(document.getElementById("root")!).render(
  <StrictMode><NextIntlClientProvider locale="en" messages={{ editor }}><TooltipProvider><App /></TooltipProvider></NextIntlClientProvider></StrictMode>,
);
