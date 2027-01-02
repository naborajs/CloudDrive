import { Download, Github, GitCommitHorizontal } from 'lucide-react';
import { ThemeSwitcher } from './ThemeSwitcher';
import { SoundToggle } from './SoundToggle';
import { formatRelativeTime, type LatestCommitInfo } from '../../lib/githubActivity';
import { analytics } from '../../lib/analytics';

export function LiquidGlassNav({
  version,
  latestCommit,
}: {
  version: string;
  latestCommit: LatestCommitInfo;
}) {
  return (
    <header className="fixed top-3 left-0 right-0 z-50 px-2.5 sm:px-6 pointer-events-none">
      <nav
        className="liquid-glass-nav mx-auto flex max-w-5xl items-center justify-between gap-1.5 sm:gap-3 rounded-lg px-2.5 py-2 sm:px-4 pointer-events-auto"
        aria-label="Primary Navigation"
      >
        {/* Left Brand */}
        <a href="#top" className="flex items-center gap-1.5 sm:gap-2 min-w-0 shrink">
          <img
            src="/media/logos/clouddrive.png"
            alt="NS Cloud Drive"
            className="h-7 w-7 sm:h-8 sm:w-8 object-contain shrink-0"
          />
          <span className="text-[13px] sm:text-sm font-bold tracking-tight whitespace-nowrap" style={{ color: 'var(--fg)' }}>
            NS Cloud Drive
          </span>
          <span
            className="rounded-lg px-1.5 py-0.5 text-[10px] font-mono-code font-semibold whitespace-nowrap shrink-0 hidden min-[420px]:inline-flex items-center gap-1.5"
            style={{
              background: 'color-mix(in srgb, var(--success) 15%, transparent)',
              color: 'var(--success)',
            }}
            title="Auto-synced from latest GitHub Release"
          >
            <span aria-hidden="true" className="status-lamp lamp-live lamp-pulse" style={{ width: 5.5, height: 5.5 }} />
            v{version}
          </span>
        </a>

        {/* Middle: GitHub UI-Style Latest Commit Pill */}
        <a
          href={latestCommit.url}
          target="_blank"
          rel="noreferrer"
          onClick={() => void analytics.track('external_link', 'navigation', 'latest_commit_nav')}
          className="hidden md:flex items-center gap-2 rounded-xl border px-2.5 py-1 text-[11px] min-w-0 max-w-md flex-1 transition hover:opacity-95"
          style={{
            borderColor: 'var(--border)',
            background: 'color-mix(in srgb, var(--canvas-alt) 85%, transparent)',
            color: 'var(--fg-muted)',
          }}
          title={`${latestCommit.authorLogin}: ${latestCommit.message}`}
        >
          <img
            src={latestCommit.authorAvatar}
            alt={latestCommit.authorLogin}
            className="h-4 w-4 rounded-full shrink-0"
          />
          <span className="font-semibold truncate shrink-0" style={{ color: 'var(--fg)' }}>
            {latestCommit.authorLogin}
          </span>
          <span className="truncate flex-1">{latestCommit.message}</span>
          <span
            className="inline-flex items-center gap-1 font-mono-code text-[10px] shrink-0 px-1.5 py-0.5 rounded"
            style={{ background: 'var(--muted)', color: 'var(--primary)' }}
          >
            <GitCommitHorizontal className="h-3 w-3" />
            {latestCommit.shortSha}
          </span>
          <span className="text-[10px] font-mono-code shrink-0 opacity-75">
            {formatRelativeTime(latestCommit.date)}
          </span>
        </a>

        {/* Right Icon Controls + Download */}
        <div className="flex items-center gap-1.5 shrink-0">
          <SoundToggle />
          <ThemeSwitcher />
          <a
            href="https://github.com/naborajs/CloudDrive"
            target="_blank"
            rel="noreferrer"
            onClick={() => void analytics.track('external_link', 'navigation', 'github_repo')}
            className="pressable flex h-8 w-8 items-center justify-center rounded-xl border"
            style={{
              borderColor: 'var(--border)',
              background: 'color-mix(in srgb, var(--card) 85%, transparent)',
              color: 'var(--fg)',
            }}
            aria-label="GitHub Repository"
            title="GitHub Repository"
          >
            <Github className="h-4 w-4" />
          </a>
          <a
            href="#downloads"
            onClick={() => void analytics.track('section_view', 'navigation', 'header_download_cta')}
            className="pressable flex items-center justify-center gap-1.5 rounded-lg px-2.5 sm:px-3.5 py-1.5 text-xs font-semibold shadow-sm shrink-0"
            style={{
              background: 'var(--primary)',
              color: 'var(--primary-fg)',
            }}
            aria-label="Download NS Cloud Drive"
          >
            <Download className="h-3.5 w-3.5 shrink-0" />
            <span className="hidden sm:inline">Download</span>
          </a>
        </div>
      </nav>
    </header>
  );
}
