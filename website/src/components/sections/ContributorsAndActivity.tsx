import { useMemo } from 'react';
import { motion } from 'framer-motion';
import {
  ExternalLink,
  GitCommitHorizontal,
  Crown,
  Users,
  ShieldCheck,
  CalendarDays,
  Clock,
  Heart,
} from 'lucide-react';
import ContributionSkyline from '../ui/contribution-skyline';
import {
  MAINTAINER_LOGINS,
  formatRelativeTime,
  type RepoActivitySnapshot,
  type RepoContributor,
} from '../../lib/githubActivity';
import { useTheme } from '../../hooks/useTheme';
import { analytics } from '../../lib/analytics';

export function ContributorsAndActivity({
  activity,
}: {
  activity: RepoActivitySnapshot;
  reducedMotion?: boolean;
}) {
  const { theme } = useTheme();

  const skylinePalette = useMemo(() => {
    if (theme.familyId === 'signal-ember') return 'ember' as const;
    if (theme.familyId === 'translucent') return 'github' as const;
    return 'ocean' as const;
  }, [theme.familyId]);

  const owner = useMemo(
    () => activity.contributors.find((c) => c.login.toLowerCase() === 'naborajs') ?? activity.contributors[0],
    [activity.contributors]
  );

  const todayUtc = useMemo(() => new Date().toISOString().slice(0, 10), []);

  // Maintainers list (avatar-only; resolved dynamically from live GitHub contributors)
  const maintainers = useMemo<RepoContributor[]>(() => {
    const byLogin = new Map(activity.contributors.map((c) => [c.login.toLowerCase(), c]));
    return MAINTAINER_LOGINS.map((login) => {
      const found = byLogin.get(login.toLowerCase());
      if (found) return found;
      return {
        login,
        avatarUrl: `https://github.com/${encodeURIComponent(login)}.png?size=120`,
        profileUrl: `https://github.com/${encodeURIComponent(login)}`,
        contributions: 0,
        type: 'User' as const,
      };
    });
  }, [activity.contributors]);

  return (
    <section id="community" className="scroll-mt-24 ambient-section-wash py-20 sm:py-24 px-4 sm:px-6">
      <div className="mx-auto max-w-6xl space-y-5">
        {/* Header */}
        <div className="flex flex-col md:flex-row md:items-end justify-between gap-4 pb-1">
          <div className="max-w-2xl space-y-1.5">
            <div className="text-xs font-mono-code font-semibold uppercase tracking-widest" style={{ color: 'var(--primary)' }}>
              naborajs / CloudDrive
            </div>
            <h2 className="text-3xl sm:text-4xl font-bold tracking-tight">
              Built in the open, commit by commit.
            </h2>
          </div>
          <a
            href="https://github.com/naborajs/CloudDrive/graphs/contributors"
            target="_blank"
            rel="noreferrer"
            onClick={() => void analytics.track('external_link', 'engagement', 'contributors_graph')}
            className="pressable inline-flex items-center gap-2 rounded-lg border px-4 py-2 text-xs font-semibold self-start surface-card"
            style={{ color: 'var(--fg)' }}
          >
            <img
              src="/media/mascot/loop/contribute.webp"
              alt="Loop inviting contributors"
              loading="lazy"
              className="h-5 w-5 object-contain shrink-0"
            />
            Contribute on GitHub <ExternalLink className="h-3.5 w-3.5" />
          </a>
        </div>

        {/* 3D Isometric Contribution Skyline (Repo-Only) */}
        <ContributionSkyline
          data={activity.days}
          endDate={todayUtc}
          defaultView="3d"
          palette={skylinePalette}
          unit="commit"
          title={
            <span>
              <strong className="font-semibold tabular-nums">
                {activity.days.reduce((s, d) => s + d.count, 0).toLocaleString()}
              </strong>{' '}
              commits to <span className="font-mono-code font-semibold" style={{ color: 'var(--primary)' }}>naborajs/CloudDrive</span> in the last year
            </span>
          }
        />

        {/* 1. TOP COMPACT BAR: Owner & Author (Naboraj Sarkar) */}
        {owner && (
          <div className="surface-card p-5 sm:p-6 flex flex-col lg:flex-row lg:items-center justify-between gap-5">
            {/* Left: Avatar + Name + Role + Website */}
            <div className="flex items-center gap-4 min-w-0">
              <a
                href={owner.profileUrl}
                target="_blank"
                rel="noreferrer"
                className="relative shrink-0"
              >
                <img
                  src={owner.avatarUrl}
                  alt={owner.login}
                  className="h-14 w-14 rounded-full object-cover border-2 shadow-sm"
                  style={{ borderColor: 'var(--primary)' }}
                />
                <span
                  className="absolute -bottom-1 -right-1 flex h-5 w-5 items-center justify-center rounded-full border-2"
                  style={{ background: 'var(--primary)', borderColor: 'var(--card)', color: 'var(--primary-fg)' }}
                  title="Owner & Author"
                >
                  <Crown className="h-2.5 w-2.5" />
                </span>
              </a>
              <div className="min-w-0 space-y-1">
                <div className="flex flex-wrap items-center gap-2">
                  <span className="text-lg font-bold tracking-tight">Naboraj Sarkar</span>
                  <span
                    className="rounded-md px-2 py-0.5 text-[10px] font-mono-code font-semibold"
                    style={{
                      background: 'color-mix(in srgb, var(--primary) 14%, transparent)',
                      color: 'var(--primary)',
                    }}
                  >
                    Owner &amp; Author
                  </span>
                </div>
                <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
                  <span className="font-mono-code" style={{ color: 'var(--fg-muted)' }}>
                    @{owner.login}
                  </span>
                  <a
                    href="https://naborajs.me"
                    target="_blank"
                    rel="noreferrer"
                    className="inline-flex items-center gap-1 font-semibold hover:underline"
                    style={{ color: 'var(--primary)' }}
                  >
                    naborajs.me <ExternalLink className="h-3 w-3" />
                  </a>
                </div>
              </div>
            </div>

            {/* Middle: Compact Inline Stats (Active, Last Active, Total Commits) */}
            <div className="flex flex-wrap items-center gap-2.5">
              {[
                { icon: CalendarDays, label: 'Active', value: activity.maintainerActiveSince || 'Oct 2026', color: 'var(--info)' },
                { icon: Clock, label: 'Last Active', value: formatRelativeTime(activity.maintainerLastActive || activity.latestCommit.date), color: 'var(--success)' },
                { icon: GitCommitHorizontal, label: 'Total Commits', value: activity.totalCommits.toLocaleString(), color: 'var(--primary)' },
              ].map((stat) => {
                const Icon = stat.icon;
                return (
                  <div
                    key={stat.label}
                    className="rounded-lg border px-3.5 py-2 min-w-[116px]"
                    style={{
                      borderColor: 'var(--border)',
                      background: 'color-mix(in srgb, var(--canvas-alt) 72%, transparent)',
                    }}
                  >
                    <div className="flex items-center gap-1 text-[10px]" style={{ color: 'var(--fg-muted)' }}>
                      <Icon className="h-3 w-3 shrink-0" style={{ color: stat.color }} />
                      <span>{stat.label}</span>
                    </div>
                    <div className="text-sm font-bold font-mono-code mt-0.5" style={{ color: 'var(--fg)' }}>
                      {stat.value}
                    </div>
                  </div>
                );
              })}
            </div>

            {/* Right: Compact Brand Mascot */}
            <img
              src="/media/mascot/otter-community.webp"
              alt="3D Cloud Otter mascot"
              loading="lazy"
              className="hidden sm:block h-24 w-24 object-contain shrink-0 self-center"
              style={{ filter: 'drop-shadow(0 10px 18px rgba(15, 23, 42, 0.14))' }}
            />
          </div>
        )}

        {/* 2. UNIFIED CARD: Maintainers on top, Contributors below (same avatar size, auto-synced from GitHub) */}
        <div className="surface-card p-5 sm:p-6 space-y-5">
          {/* Thanking Our Maintainers */}
          <div className="space-y-3.5">
            <div className="space-y-0.5">
              <div className="flex items-center gap-2">
                <ShieldCheck className="h-4 w-4 shrink-0" style={{ color: 'var(--success)' }} />
                <h3 className="text-sm font-bold tracking-tight">
                  Thanking Our Maintainers ({maintainers.length})
                </h3>
              </div>
              <p className="text-[11px] flex items-center gap-1" style={{ color: 'var(--fg-muted)' }}>
                <Heart className="h-3 w-3 shrink-0" style={{ color: 'var(--success)' }} />
                Thank you for reviewing PRs and keeping releases running smoothly.
              </p>
            </div>

            <div className="flex flex-wrap items-center justify-start gap-2.5 sm:gap-3">
              {maintainers.map((m, idx) => (
                <motion.a
                  key={m.login}
                  href={m.profileUrl}
                  target="_blank"
                  rel="noreferrer"
                  title={`@${m.login}`}
                  aria-label={`Maintainer @${m.login}`}
                  initial={{ opacity: 0, scale: 0.86 }}
                  whileInView={{ opacity: 1, scale: 1 }}
                  viewport={{ once: true, amount: 0.2 }}
                  whileHover={{ scale: 1.12, y: -2 }}
                  transition={{ delay: idx * 0.03, type: 'spring', stiffness: 360, damping: 24 }}
                  className="rounded-full shrink-0"
                >
                  <img
                    src={m.avatarUrl}
                    alt={m.login}
                    loading="lazy"
                    decoding="async"
                    className="h-12 w-12 rounded-full object-cover border-2 shadow-sm"
                    style={{ borderColor: 'var(--success)' }}
                  />
                </motion.a>
              ))}
            </div>
          </div>

          <div className="border-t" style={{ borderColor: 'var(--border)' }} />

          {/* Thanking Our Contributors (auto-populated & paginated from GitHub API) */}
          <div className="space-y-3.5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-3 min-w-0">
                <img
                  src="/media/mascot/loop/thank-you.webp"
                  alt="Loop saying thank you with a heart"
                  loading="lazy"
                  decoding="async"
                  className="h-10 w-10 object-contain shrink-0"
                />
                <div className="space-y-0.5">
                  <div className="flex items-center gap-2">
                    <Users className="h-4 w-4 shrink-0" style={{ color: 'var(--primary)' }} />
                    <h3 className="text-sm font-bold tracking-tight">
                      Thanking Our Contributors ({activity.contributors.length})
                    </h3>
                  </div>
                  <p className="text-[11px] flex items-center gap-1" style={{ color: 'var(--fg-muted)' }}>
                    <Heart className="h-3 w-3 shrink-0" style={{ color: 'var(--destructive)' }} />
                    Thank you for your code, fixes, docs, and ideas.
                  </p>
                </div>
              </div>
              <a
                href="https://github.com/naborajs/CloudDrive/issues"
                target="_blank"
                rel="noreferrer"
                className="inline-flex items-center gap-1.5 text-[11px] font-semibold hover:underline shrink-0"
                style={{ color: 'var(--primary)' }}
              >
                <img
                  src="/media/mascot/loop/pull-request.webp"
                  alt="Loop pull request guide"
                  loading="lazy"
                  className="h-5 w-5 object-contain shrink-0"
                />
                <code className="font-mono-code px-1 py-0.5 rounded" style={{ background: 'var(--muted)' }}>/assign</code> →
              </a>
            </div>

            <div className="flex flex-wrap items-center justify-start gap-2.5 sm:gap-3">
              {activity.contributors.map((person, idx) => (
                <motion.a
                  key={person.login}
                  href={person.profileUrl}
                  target="_blank"
                  rel="noreferrer"
                  title={`@${person.login}`}
                  aria-label={`@${person.login} on GitHub`}
                  initial={{ opacity: 0, scale: 0.86 }}
                  whileInView={{ opacity: 1, scale: 1 }}
                  viewport={{ once: true, amount: 0.1 }}
                  whileHover={{ scale: 1.12, y: -2 }}
                  transition={{ delay: Math.min(idx, 20) * 0.025, type: 'spring', stiffness: 360, damping: 24 }}
                  onClick={() => void analytics.track('external_link', 'engagement', `contributor_${person.login}`)}
                  className="rounded-full shrink-0"
                >
                  <img
                    src={person.avatarUrl}
                    alt={person.login}
                    loading="lazy"
                    decoding="async"
                    className="h-12 w-12 rounded-full object-cover border-2 shadow-sm"
                    style={{
                      borderColor:
                        person.login.toLowerCase() === 'naborajs' ? 'var(--primary)' : 'var(--border)',
                    }}
                  />
                </motion.a>
              ))}
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
