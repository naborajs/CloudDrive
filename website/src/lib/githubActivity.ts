import type { ContributionDay } from '../components/ui/contribution-skyline';

export interface RepoContributor {
  login: string;
  avatarUrl: string;
  profileUrl: string;
  contributions: number;
  type: 'User' | 'Bot';
}

export interface LatestCommitInfo {
  sha: string;
  shortSha: string;
  message: string;
  authorLogin: string;
  authorAvatar: string;
  url: string;
  date: string;
}

export interface RepoActivitySnapshot {
  days: ContributionDay[];
  contributors: RepoContributor[];
  latestCommit: LatestCommitInfo;
  stars: number;
  forks: number;
  openIssues: number;
  closedIssues: number;
  totalCommits: number;
  maintainerActiveSince: string;
  maintainerLastActive: string;
  live: boolean;
}

export const FALLBACK_DAYS: ContributionDay[] = [
  { date: '2026-10-22', count: 144 },
  { date: '2026-10-23', count: 142 },
  { date: '2026-10-24', count: 152 },
  { date: '2026-10-25', count: 69 },
  { date: '2026-10-26', count: 43 },
  { date: '2026-10-28', count: 15 },
  { date: '2026-10-29', count: 4 },
  { date: '2026-10-30', count: 21 },
  { date: '2026-11-12', count: 58 },
  { date: '2026-11-13', count: 39 },
  { date: '2026-11-18', count: 18 },
  { date: '2026-11-19', count: 23 },
  { date: '2026-11-20', count: 2 },
  { date: '2026-11-21', count: 30 },
  { date: '2026-11-22', count: 33 },
  { date: '2026-11-24', count: 15 },
  { date: '2026-11-25', count: 12 },
  { date: '2026-11-26', count: 19 },
  { date: '2026-11-28', count: 36 },
  { date: '2026-12-04', count: 32 },
  { date: '2026-12-05', count: 117 },
  { date: '2026-12-09', count: 1 },
  { date: '2026-12-20', count: 3 },
  { date: '2026-12-23', count: 10 },
  { date: '2026-12-24', count: 18 },
  { date: '2026-12-25', count: 7 },
  { date: '2026-12-26', count: 1 },
  { date: '2026-12-27', count: 1 },
  { date: '2026-12-29', count: 11 },
  { date: '2026-12-30', count: 4 },
  { date: '2026-12-31', count: 3 },
];

export const FALLBACK_LATEST_COMMIT: LatestCommitInfo = {
  sha: '3f19181',
  shortSha: '3f19181',
  message: 'chore(release): prepare v2.2.13 (telemetry v2, Azure Blue theme & CI guards)',
  authorLogin: 'naborajs',
  authorAvatar: 'https://github.com/naborajs.png?size=64',
  url: 'https://github.com/naborajs/CloudDrive/commit/3f19181',
  date: '2026-12-30T20:07:53Z',
};

export const FALLBACK_CONTRIBUTORS: RepoContributor[] = [
  {
    login: 'naborajs',
    avatarUrl: 'https://github.com/naborajs.png?size=120',
    profileUrl: 'https://github.com/naborajs',
    contributions: 1080,
    type: 'User',
  },
  {
    login: 'devkappiushon',
    avatarUrl: 'https://github.com/devkappiushon.png?size=120',
    profileUrl: 'https://github.com/devkappiushon',
    contributions: 1,
    type: 'User',
  },
  {
    login: 'dependabot[bot]',
    avatarUrl: 'https://avatars.githubusercontent.com/in/29110?s=120',
    profileUrl: 'https://github.com/apps/dependabot',
    contributions: 2,
    type: 'Bot',
  },
];

export const MAINTAINER_LOGINS: readonly string[] = ['naborajs'];

const CACHE_KEY = 'nscd_repo_activity_v4';
const CACHE_TTL_MS = 10 * 60 * 1000;
const MAX_CONTRIBUTOR_PAGES = 5;

interface GhContributor {
  login: string;
  avatar_url: string;
  html_url: string;
  contributions: number;
  type: string;
}

interface GhWeeklyCommit {
  week: number;
  days: number[];
}

interface GhCommit {
  sha: string;
  html_url: string;
  commit: { message: string; author: { date: string; name: string } };
  author: { login: string; avatar_url: string } | null;
}

async function fetchJsonWithTimeout<T>(url: string, ms = 6000): Promise<T | null> {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), ms);
  try {
    const res = await fetch(url, {
      headers: { Accept: 'application/vnd.github+json' },
      signal: controller.signal,
    });
    if (!res.ok) return null;
    return (await res.json()) as T;
  } catch {
    return null;
  } finally {
    window.clearTimeout(timer);
  }
}

export function formatRelativeTime(iso: string | undefined): string {
  if (!iso) return 'Recently';
  const ts = new Date(iso).getTime();
  if (!Number.isFinite(ts)) return 'Recently';
  const diffSec = Math.max(0, Math.round((Date.now() - ts) / 1000));
  if (diffSec < 60) return 'just now';
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m ago`;
  if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h ago`;
  const days = Math.floor(diffSec / 86400);
  if (days < 30) return `${days}d ago`;
  return new Date(ts).toLocaleDateString();
}

async function fetchAllContributors(): Promise<GhContributor[] | null> {
  const all: GhContributor[] = [];
  const seen = new Set<string>();
  for (let page = 1; page <= MAX_CONTRIBUTOR_PAGES; page++) {
    const batch = await fetchJsonWithTimeout<GhContributor[]>(
      `https://api.github.com/repos/naborajs/CloudDrive/contributors?per_page=100&page=${page}`
    );
    if (!Array.isArray(batch)) {
      return all.length > 0 ? all : null;
    }
    for (const c of batch) {
      const key = c?.login?.toLowerCase();
      if (!key || seen.has(key)) continue;
      seen.add(key);
      all.push(c);
    }
    if (batch.length < 100) break;
  }
  return all.length > 0 ? all : null;
}

export async function fetchRepoActivity(): Promise<RepoActivitySnapshot> {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as { at: number; data: RepoActivitySnapshot };
      if (
        Date.now() - parsed.at < CACHE_TTL_MS &&
        parsed.data?.days?.length > 0 &&
        parsed.data?.latestCommit &&
        parsed.data?.maintainerActiveSince &&
        parsed.data?.maintainerLastActive
      ) {
        return parsed.data;
      }
    }
  } catch {
    // ignore storage errors
  }

  const [repoMeta, contributorsRaw, commitActivityRaw, commitsRaw, closedIssuesRaw, maintainerCommitsRaw] = await Promise.all([
    fetchJsonWithTimeout<{ stargazers_count: number; forks_count: number; open_issues_count: number; created_at?: string }>(
      'https://api.github.com/repos/naborajs/CloudDrive'
    ),
    fetchAllContributors(),
    fetchJsonWithTimeout<GhWeeklyCommit[]>(
      'https://api.github.com/repos/naborajs/CloudDrive/stats/commit_activity'
    ),
    fetchJsonWithTimeout<GhCommit[]>(
      'https://api.github.com/repos/naborajs/CloudDrive/commits?per_page=1'
    ),
    fetchJsonWithTimeout<{ total_count?: number }>(
      'https://api.github.com/search/issues?q=repo:naborajs/CloudDrive+is:issue+is:closed&per_page=1'
    ),
    fetchJsonWithTimeout<GhCommit[]>(
      'https://api.github.com/repos/naborajs/CloudDrive/commits?author=naborajs&per_page=1'
    ),
  ]);

  let days: ContributionDay[] = FALLBACK_DAYS;
  let live = false;

  if (Array.isArray(commitActivityRaw) && commitActivityRaw.length > 0) {
    const mapped: ContributionDay[] = [];
    for (const wk of commitActivityRaw) {
      if (!wk || !Array.isArray(wk.days)) continue;
      wk.days.forEach((cnt, dIdx) => {
        if (cnt > 0) {
          const ts = (wk.week + dIdx * 86400) * 1000;
          mapped.push({ date: new Date(ts).toISOString().slice(0, 10), count: cnt });
        }
      });
    }
    if (mapped.length > 0) {
      days = mapped;
      live = true;
    }
  }

  const contributors: RepoContributor[] =
    Array.isArray(contributorsRaw) && contributorsRaw.length > 0
      ? contributorsRaw.map((c) => ({
          login: c.login,
          avatarUrl: c.avatar_url,
          profileUrl: c.html_url,
          contributions: c.contributions,
          type: c.type === 'Bot' ? 'Bot' : 'User',
        }))
      : FALLBACK_CONTRIBUTORS;

  const latestRaw = Array.isArray(commitsRaw) && commitsRaw[0] ? commitsRaw[0] : null;
  const latestCommit: LatestCommitInfo = latestRaw
    ? {
        sha: latestRaw.sha,
        shortSha: latestRaw.sha.slice(0, 7),
        message: latestRaw.commit.message.split('\n')[0],
        authorLogin: latestRaw.author?.login || latestRaw.commit.author.name,
        authorAvatar: latestRaw.author?.avatar_url || 'https://github.com/naborajs.png?size=64',
        url: latestRaw.html_url,
        date: latestRaw.commit.author.date,
      }
    : FALLBACK_LATEST_COMMIT;

  const maintainerLastRaw = Array.isArray(maintainerCommitsRaw) && maintainerCommitsRaw[0] ? maintainerCommitsRaw[0] : null;
  const maintainerActiveSince = repoMeta?.created_at
    ? new Date(repoMeta.created_at).toLocaleDateString('en-US', { month: 'short', year: 'numeric' })
    : 'Oct 2026';
  const maintainerLastActive = maintainerLastRaw?.commit.author.date || latestCommit.date;

  const totalCommits = contributors.reduce((acc, c) => acc + c.contributions, 0);
  if (repoMeta || latestRaw || Array.isArray(contributorsRaw)) live = true;

  const snapshot: RepoActivitySnapshot = {
    days,
    contributors,
    latestCommit,
    stars: repoMeta?.stargazers_count ?? 0,
    forks: repoMeta?.forks_count ?? 0,
    openIssues: repoMeta?.open_issues_count ?? 0,
    closedIssues: closedIssuesRaw?.total_count ?? 0,
    totalCommits,
    maintainerActiveSince,
    maintainerLastActive,
    live,
  };

  if (live) {
    try {
      localStorage.setItem(CACHE_KEY, JSON.stringify({ at: Date.now(), data: snapshot }));
    } catch {
      // ignore quota
    }
  }

  return snapshot;
}
