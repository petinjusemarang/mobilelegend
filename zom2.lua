== script/autofarmraid.lua
244:    WEBHOOK_NORMAL = "<hidden>",
245:    WEBHOOK_SPECIAL = "<hidden>",
246:    WEBHOOK_BAG = "<hidden>", -- bag reminder (All in One / Raid + Tower only)
247:    WEB_URL = "<hidden>",              -- Veza website, e.g. "<hidden>" (All in One / Raid + Tower only)
248:    WEB_KEY = "<hidden>", -- same value as AGENT_KEY on Vercel
== script/autotower.lua
== script/autofarmafk.lua
== script/build/director.lua
714:-- WEB_URL/api/report. The item list only when it changed, or every WEB_ITEMS_EVERY.
715:-- WEB_URL and WEB_KEY live in the raid CONFIG; both empty = nothing is sent.
1850:-- hands each character its part on WEB_URL/api/trade:
2450:                    code == 401 and "<hidden>" or ""))
2462:-- WEB_URL/api/icons. Only icons the site asked for, a few at a time.
vezaweb/app/page.tsx:207:            <p className="muted">Put WEB_URL and WEB_KEY in the script and run it. Characters show up here after their first report.</p>
vezaweb:
README.md
app
components
data
lib
middleware.ts
next-env.d.ts
next.config.ts
node_modules
package-lock.json
package.json
public
supabase
tsconfig.json
tsconfig.tsbuildinfo

vezaweb/app/api:
control
discard
icon
icons
lock
log
login
logout
loot
remove
report
salvage
trade
tradejob
zombie
import { NextRequest, NextResponse } from "next/server";
import { COOKIE, sameText, sessionToken } from "@/lib/auth";

// Pages and APIs that work without the dashboard login. /api/report and /api/icons check the
// script key themselves.
// /api/trade (web trade, V5.11) checks the script key itself too.
// The logo and icons are open so the login page and the browser tab can show them.
const OPEN = ["/login", "/api/login", "/api/report", "/api/icons", "/api/trade", "/api/zombie/report", "/logo.svg", "/icon.png", "/apple-icon.png"];

export async function middleware(req: NextRequest) {
  const path = req.nextUrl.pathname;
  if (OPEN.some((p) => path === p || path.startsWith(p + "/"))) return NextResponse.next();

  const expected = await sessionToken();
  const cookie = req.cookies.get(COOKIE)?.value ?? "";
  if (expected && sameText(cookie, expected)) return NextResponse.next();

  if (path.startsWith("/api/")) return NextResponse.json({ error: "login required" }, { status: 401 });
  // Middleware needs a full address. Behind Railway's proxy req.url is localhost:8080,
  // so the public domain comes from the forwarded headers.
  const host = req.headers.get("x-forwarded-host") ?? req.headers.get("host") ?? req.nextUrl.host;
  const proto = (req.headers.get("x-forwarded-proto") ?? req.nextUrl.protocol.replace(":", "")).split(",")[0];
  return NextResponse.redirect(`${proto}://${host.split(",")[0]}/login`, 307);
}

export const config = {
  // /api/report is left out: it checks the script key itself, and skipping the
  // middleware saves an edge request on every report.
  matcher: ["/((?!_next/static|_next/image|favicon.ico|api/report|api/icons|api/zombie/report).*)"],
};
node_modules
.next
out
.vercel
.env
.env.*
!.env.example
*.tsbuildinfo
next-env.d.ts
import type { NextConfig } from "next";

const config: NextConfig = {
  poweredByHeader: false,
};

export default config;
13:- Script side: WEB section in `script/build/director.lua` posts to `/api/report` every 30 s (items only when changed / 10 min). `WEB_URL` / `WEB_KEY` are in `autofarmraid.lua` CONFIG next to the webhooks, exposed via `RaidMod.web()` (build.py patch).
14:- Secret: WEB_KEY is a generated random key, copy also in `RAHASIA_JANGAN_UPLOAD/vezaweb_AGENT_KEY.txt` (= AGENT_KEY on Vercel). Never print it; same rules as the webhooks.
15:- Game facts: salvage = `Store.act("salvage", { uids = {...} })` (from ClientScripts 59_smith.lua); lock = `Store.act("lock", { uid })` (a toggle). Mat display names: `Items.STACK[key].name.en`; rarity rank: `Items.RARITY[r].idx`. Radiance Core key = `AuraR
39:Auto discard (2026-12-22, All in One V5.3): page /discard (app/discard/page.tsx, components/DiscardPanel.tsx, lib/discard.ts, /api/discard), table discard_rules (supabase/013_discard.sql: user_id null = all, kind mat|gear, key = mat id or gear name without 
55:Also built 2026-12-28 (not deployed): character row written to Supabase only every 5 min (memory is live), unchanged bag/build not rewritten = less Railway egress. Railway bill 30 Nov-30 Dec: $5.46 = memory 4.08 + egress 0.97 + CPU 0.40 (vezapix ~325 MB, pe
58:**2026-12-28 Supabase move:** user moves to a NEW Supabase project (own new organization), starting empty is fine; must never pass the free quota. Prepared locally, not deployed: `supabase/all_in_one.sql` (schema + 002..017), `lib/budget.ts` (counts traffic
0
