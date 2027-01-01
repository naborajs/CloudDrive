import type { ContributionDay } from '../components/ui/contribution-skyline';
import {
  CONTRIBUTORS_SNAPSHOT,
  LATEST_COMMIT_SNAPSHOT,
  REPO_META_SNAPSHOT,
} from '../data/contributors.generated';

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

export const FALLBACK_LATEST_COMMIT: LatestCommitInfo = LATEST_COMMIT_SNAPSHOT;

export const FALLBACK_CONTRIBUTORS: RepoContributor[] = CONTRIBUTORS_SNAPSHOT;

export const MAINTAINER_LOGINS: readonly string[] = ['naborajs'];

const CACHE_KEY = 'nscd_repo_activity_v5';
const LAST_GOOD_CONTRIBUTORS_KEY = 'nscd_contributors_last_good_v1';
const CACHE_TTL_MS = 10 * 60 * 1000;
const MAX_CONTRIBUTOR_PAGES = 5;

function mergeContributors(...lists: RepoContributor[][]): RepoContributor[] {
  const map = new Map<string, RepoContributor>();
  for (const list of lists) {
    if (!Array.isArray(list)) continue;
    for (const c of list) {
      const key = c?.login?.toLowerCase();
      if (!key) continue;
      const prev = map.get(key);
      if (!prev) {
        map.set(key, c);
      } else {
        map.set(key, {
          ...prev,
          avatarUrl: c.avatarUrl || prev.avatarUrl,
          profileUrl: c.profileUrl || prev.profileUrl,
          contributions: Math.max(prev.contributions, c.contributions),
          type: c.type === 'Bot' ? 'Bot' : prev.type,
        });
      }
    }
  }
  return Array.from(map.values()).sort(
    (a, b) => b.contributions - a.contributions || a.login.localeCompare(b.login)
  );
}

function readLastGoodContributors(): RepoContributor[] {
  try {
    const raw = localStorage.getItem(LAST_GOOD_CONTRIBUTORS_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw) as RepoContributor[];
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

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
  const baselineContributors = mergeContributors(FALLBACK_CONTRIBUTORS, readLastGoodContributors());

  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as { at: number; data: RepoActivitySnapshot };
      if (
        Date.now() - parsed.at < CACHE_TTL_MS &&
        parsed.data?.days?.length > 0 &&
        parsed.data?.latestCommit &&
        parsed.data?.maintainerActiveSince &&
        parsed.data?.maintainerLastActive &&
        Array.isArray(parsed.data?.contributors) &&
        parsed.data.contributors.length >= baselineContributors.length
      ) {
        return {
          ...parsed.data,
          contributors: mergeContributors(parsed.data.contributors, baselineContributors),
        };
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

  const liveContributors: RepoContributor[] =
    Array.isArray(contributorsRaw) && contributorsRaw.length > 0
      ? contributorsRaw.map((c) => ({
          login: c.login,
          avatarUrl: c.avatar_url,
          profileUrl: c.html_url,
          contributions: c.contributions,
          type: c.type === 'Bot' ? 'Bot' : 'User',
        }))
      : [];

  // Monotonic merge: never shrink the roster when GitHub API returns 403 or a partial page
  const contributors = mergeContributors(baselineContributors, liveContributors);
  if (liveContributors.length > 0) {
    try {
      localStorage.setItem(LAST_GOOD_CONTRIBUTORS_KEY, JSON.stringify(contributors));
    } catch {
      // ignore quota
    }
  }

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
    : new Date(REPO_META_SNAPSHOT.createdAt).toLocaleDateString('en-US', { month: 'short', year: 'numeric' });
  const maintainerLastActive = maintainerLastRaw?.commit.author.date || latestCommit.date;

  const totalCommits = contributors.reduce((acc, c) => acc + c.contributions, 0);
  if (repoMeta || latestRaw || Array.isArray(contributorsRaw)) live = true;

  const snapshot: RepoActivitySnapshot = {
    days,
    contributors,
    latestCommit,
    stars: repoMeta?.stargazers_count ?? REPO_META_SNAPSHOT.stars,
    forks: repoMeta?.forks_count ?? REPO_META_SNAPSHOT.forks,
    openIssues: repoMeta?.open_issues_count ?? REPO_META_SNAPSHOT.openIssues,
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
