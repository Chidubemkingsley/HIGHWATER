import { Archivo, Newsreader, IBM_Plex_Mono } from "next/font/google";
import "./globals.css";

const archivo = Archivo({
  subsets: ["latin"],
  axes: ["wdth"],
  variable: "--font-archivo",
  display: "swap",
});
const newsreader = Newsreader({
  subsets: ["latin"],
  weight: ["300", "400"],
  style: ["normal", "italic"],
  variable: "--font-newsreader",
  display: "swap",
});
const plexMono = IBM_Plex_Mono({
  subsets: ["latin"],
  weight: ["400", "500"],
  variable: "--font-plex-mono",
  display: "swap",
});

export const metadata = {
  metadataBase: new URL("https://highwater-mu.vercel.app/"),
  title: {
    default: "HIGHWATER — managers get paid for beating the LP they replaced",
    template: "%s — HIGHWATER",
  },
  description:
    "A Uniswap v4 hook where curators earn a performance fee only after beating an unmanaged HODL benchmark and clearing a high-water mark. No fee for managing. Only for winning.",
  openGraph: {
    title: "HIGHWATER — managers get paid for beating the LP they replaced",
    description:
      "Every managed LP product charges whether the manager beat a do-nothing LP or not. HIGHWATER settles the question after the epoch ends.",
    type: "website",
  },
  twitter: { card: "summary_large_image" },
};

export const viewport = {
  themeColor: "#0B0D0E",
  colorScheme: "dark",
};

export default function RootLayout({ children }) {
  return (
    <html
      lang="en"
      className={`${archivo.variable} ${newsreader.variable} ${plexMono.variable}`}
    >
      <body>
        <a href="#main" className="skip">Skip to content</a>
        {children}
      </body>
    </html>
  );
}
