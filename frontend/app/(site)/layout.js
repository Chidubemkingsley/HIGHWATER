import Link from "next/link";
import Motion from "./_components/Motion";
import "./site.css";

export default function SiteLayout({ children }) {
  return (
    <>
      <Motion />
      <header className="siteheader">
        <Link href="/" className="lockup" aria-label="HIGHWATER home">
          <span className="lockup-mark">HW</span>
          <span>Highwater</span>
        </Link>
        <nav aria-label="Primary">
          <Link className="u" href="/mechanism">Mechanism</Link>
          <Link className="u" href="/evidence">Evidence</Link>
          <Link className="u" href="/explorer">Explorer</Link>
          <Link className="u cta" href="/vault">Open vault</Link>
        </nav>
      </header>
      <main id="main">{children}</main>
      <footer className="sitefooter">
        <div className="mono">Unichain Sepolia · UHI11</div>
        <div className="mono">
          <a className="u" href="https://github.com/Chidubemkingsley/HIGHWATER">Source</a>
        </div>
      </footer>
    </>
  );
}
