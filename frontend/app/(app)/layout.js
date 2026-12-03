import Link from "next/link";
import "./app.css";

export default function AppLayout({ children }) {
  return (
    <>
      <header className="appheader">
        <Link href="/" className="lockup" aria-label="HIGHWATER home">
          <span className="lockup-mark">HW</span>
          <span>Highwater</span>
        </Link>
        <nav aria-label="App nav">
          <Link className="u" href="/mechanism">Mechanism</Link>
          <Link className="u" href="/evidence">Evidence</Link>
          <Link className="u" href="/explorer">Explorer</Link>
        </nav>
      </header>
      <main id="main" className="appmain">{children}</main>
    </>
  );
}
