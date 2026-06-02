import { NextResponse } from "next/server";

/** Vercel-hosted health check (frontend only). */
export async function GET() {
  const apiUrl = process.env.NEXT_PUBLIC_API_URL?.trim() || null;
  return NextResponse.json({
    status: "ok",
    service: "soccer-analytics-web",
    demoMode: !apiUrl,
    apiConfigured: Boolean(apiUrl),
  });
}
