import { Suspense, lazy, useEffect, useRef, useState } from 'react';
import Lenis from 'lenis';
import { ThemeProvider, useTheme } from './hooks/useTheme';
import { useDeviceTier } from './hooks/useDeviceTier';
import { fetchReleases } from './lib/github';
import { fetchPublicStats } from './lib/stats';
import {
  FALLBACK_CONTRIBUTORS,
  FALLBACK_DAYS,
  FALLBACK_LATEST_COMMIT,
  fetchRepoActivity,
  type RepoActivitySnapshot,
} from './lib/githubActivity';
import { REPO_META_SNAPSHOT } from './data/contributors.generated';
import { analytics } from './lib/analytics';
import { FALLBACK_RELEASE, type ReleaseInfo } from './data/fallbackRelease';
import { FALLBACK_STATS, type PublicStats } from './data/fallbackStats';
import { LiquidGlassNav } from './components/ui/LiquidGlassNav';
import { Hero } from './components/sections/Hero';
import { attachGlobalSoundListeners } from './lib/sound';
import { PostDownloadBridge } from './components/ui/PostDownloadBridge';

// Code-split below-the-fold sections so the initial hero paints immediately
const InteractiveAppDemo = lazy(() =>
  import('./components/demo/InteractiveAppDemo').then((m) => ({ default: m.InteractiveAppDemo }))
);
const ParallaxExplorer = lazy(() =>
  import('./components/sections/ParallaxExplorer').then((m) => ({ default: m.ParallaxExplorer }))
);
const BenchmarkAndArch = lazy(() =>
  import('./components/sections/BenchmarkAndArch').then((m) => ({ default: m.BenchmarkAndArch }))
);
const CompanionAndSecurity = lazy(() =>
  import('./components/sections/CompanionAndSecurity').then((m) => ({ default: m.CompanionAndSecurity }))
);
const VideoTheater = lazy(() =>
  import('./components/sections/VideoTheater').then((m) => ({ default: m.VideoTheater }))
);
const DownloadsHub = lazy(() =>
  import('./components/sections/DownloadsHub').then((m) => ({ default: m.DownloadsHub }))
);
const ContributorsAndActivity = lazy(() =>
  import('./components/sections/ContributorsAndActivity').then((m) => ({ default: m.ContributorsAndActivity }))
);
const Footer = lazy(() =>
  import('./components/sections/Footer').then((m) => ({ default: m.Footer }))
);

function WebsiteShell() {
  const { themeId } = useTheme();
  const device = useDeviceTier();
  const scrollRef = useRef(0);
  const milestoneRef = useRef<Set<number>>(new Set());

  const [latestRelease, setLatestRelease] = useState<ReleaseInfo>(FALLBACK_RELEASE);
  const [releaseHistory, setReleaseHistory] = useState<ReleaseInfo[]>([FALLBACK_RELEASE]);
  const [releasesLive, setReleasesLive] = useState(false);

  const [stats, setStats] = useState<PublicStats>(FALLBACK_STATS);
  const [statsLive, setStatsLive] = useState(false);

  const [activity, setActivity] = useState<RepoActivitySnapshot>({
    days: FALLBACK_DAYS,
    contributors: FALLBACK_CONTRIBUTORS,
    latestCommit: FALLBACK_LATEST_COMMIT,
    stars: REPO_META_SNAPSHOT.stars,
    forks: REPO_META_SNAPSHOT.forks,
    openIssues: REPO_META_SNAPSHOT.openIssues,
    closedIssues: 0,
    totalCommits: FALLBACK_CONTRIBUTORS.reduce((sum, c) => sum + c.contributions, 0),
    maintainerActiveSince: 'Oct 2026',
    maintainerLastActive: FALLBACK_LATEST_COMMIT.date,
    live: false,
  });

  useEffect(() => {
    analytics.setContext(themeId, device.gpuTier);
    analytics.init();
  }, [themeId, device.gpuTier]);

  useEffect(() => attachGlobalSoundListeners(), []);

  useEffect(() => {
    fetchReleases().then((res) => {
      setLatestRelease(res.latest);
      setReleaseHistory(res.history);
      setReleasesLive(res.live);
    });
    fetchPublicStats().then((res) => {
      setStats(res.stats);
      setStatsLive(res.live);
    });
    fetchRepoActivity().then(setActivity);
  }, []);

  // Smooth scrolling (Lenis) + scroll-progress uniform feed for 3D camera
  useEffect(() => {
    const updateScroll = () => {
      const max = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
      const progress = Math.max(0, Math.min(1, window.scrollY / max));
      scrollRef.current = progress;
      const pct = Math.round(progress * 100);
      analytics.updateScroll(pct);
      for (const m of [25, 50, 75, 100]) {
        if (pct >= m && !milestoneRef.current.has(m)) {
          milestoneRef.current.add(m);
          analytics.track('scroll_milestone', 'engagement', `${m}%`);
        }
      }
    };

    window.addEventListener('scroll', updateScroll, { passive: true });

    let lenis: Lenis | null = null;
    let rafId = 0;
    if (!device.reducedMotion) {
      lenis = new Lenis({ lerp: 0.085, smoothWheel: true });
      const raf = (time: number) => {
        lenis?.raf(time);
        rafId = requestAnimationFrame(raf);
      };
      rafId = requestAnimationFrame(raf);
    }

    const onModalToggle = (e: Event) => {
      const open = Boolean((e as CustomEvent<boolean>).detail);
      if (open) {
        lenis?.stop();
        document.documentElement.style.overflow = 'hidden';
        document.body.style.overflow = 'hidden';
      } else {
        lenis?.start();
        document.documentElement.style.overflow = '';
        document.body.style.overflow = '';
      }
    };
    window.addEventListener('nscd-modal-toggle', onModalToggle);

    return () => {
      window.removeEventListener('scroll', updateScroll);
      window.removeEventListener('nscd-modal-toggle', onModalToggle);
      document.documentElement.style.overflow = '';
      document.body.style.overflow = '';
      if (rafId) cancelAnimationFrame(rafId);
      lenis?.destroy();
    };
  }, [device.reducedMotion]);

  return (
    <div className="min-h-screen w-full" style={{ background: 'var(--canvas)', color: 'var(--fg)' }}>
      <LiquidGlassNav version={latestRelease.version} latestCommit={activity.latestCommit} />

      <main>
        <Hero
          version={latestRelease.version}
          latestRelease={latestRelease}
          stats={stats}
          statsLive={statsLive}
          device={device}
          scrollRef={scrollRef}
        />

        {/* Interactive Everything Sandbox */}
        <section id="demo" className="scroll-mt-24 ambient-section-wash py-24 sm:py-32 px-4 sm:px-6 relative overflow-hidden">
          <div className="mx-auto max-w-6xl space-y-10">
            <div className="grid grid-cols-1 md:grid-cols-[1.35fr_0.65fr] items-center gap-6">
              <div className="max-w-2xl space-y-2.5 text-center md:text-left">
                <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--primary)' }}>
                  Interactive Desktop Replica
                </div>
                <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
                  Test everything right in your browser.
                </h2>
              </div>
              <div className="hidden md:flex justify-center">
                <img
                  src="/media/mascot/otter-demo.webp"
                  alt="3D Cloud Otter showing off the NS Cloud Drive desktop demo"
                  className="w-48 h-48 object-contain"
                  style={{ filter: 'drop-shadow(0 16px 26px rgba(15, 23, 42, 0.14))' }}
                  loading="lazy"
                />
              </div>
            </div>
            <Suspense fallback={<div className="min-h-[420px] rounded-xl surface-card" />}>
              <InteractiveAppDemo />
            </Suspense>
          </div>
        </section>

        <Suspense fallback={<div className="min-h-[240px]" />}>
          <ParallaxExplorer />
          <BenchmarkAndArch reducedMotion={device.reducedMotion} />
          <CompanionAndSecurity reducedMotion={device.reducedMotion} />
          <VideoTheater />
          <DownloadsHub latest={latestRelease} history={releaseHistory} live={releasesLive} stats={stats} />
          <ContributorsAndActivity activity={activity} reducedMotion={device.reducedMotion} />
        </Suspense>
      </main>

      <Suspense fallback={null}>
        <Footer stats={stats} statsLive={statsLive} />
      </Suspense>
      <PostDownloadBridge />
    </div>
  );
}

export default function App() {
  return (
    <ThemeProvider>
      <WebsiteShell />
    </ThemeProvider>
  );
}
