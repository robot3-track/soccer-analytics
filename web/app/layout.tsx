import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Soccer Analytics",
  description: "YOLOv8 player tracking, pitch maps, and match statistics",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>
        <div className="min-h-screen flex flex-col">
          <div className="flex-1 max-w-6xl w-full mx-auto px-4 sm:px-6 py-8 md:py-10">
            {children}
          </div>
          <footer className="py-6 text-center text-xs text-zinc-600">
            YOLOv8 · ByteTrack · Pitch homography
          </footer>
        </div>
      </body>
    </html>
  );
}
