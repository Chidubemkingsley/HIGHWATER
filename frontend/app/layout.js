import "./globals.css";

export const metadata = {
  metadataBase: new URL("https://high-water-delta.vercel.app/"),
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
    images: [{ url: "/logo.jpg", width: 1024, height: 1024, alt: "HIGHWATER logo" }],
  },
  icons: { icon: "/logo.jpg" },
  twitter: { card: "summary_large_image", images: ["/logo.jpg"] },
};

export const viewport = {
  themeColor: "#0B0D0E",
  colorScheme: "dark",
};

export default function RootLayout({ children }) {
  return (
    <html lang="en">
      <head>
        <link rel="preconnect" href="https://fonts.googleapis.com" />
        <link
          rel="preconnect"
          href="https://fonts.gstatic.com"
          crossOrigin="anonymous"
        />
        <link
          href="https://fonts.googleapis.com/css2?family=Archivo:ital,wdth,wght@0,75..125,400..700;1,75..125,400..700&family=Newsreader:ital,wght@0,300;0,400;1,300;1,400&family=IBM+Plex+Mono:wght@400;500&display=swap"
          rel="stylesheet"
        />
      </head>
      <body>
        <a href="#main" className="skip">
          Skip to content
        </a>
        {children}
      </body>
    </html>
  );
}
