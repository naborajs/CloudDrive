export interface BadgePalette {
  label: string;
  accent: string;
  bgDark: string;
  bgLight: string;
}

const PROVIDER_BADGES: Record<string, BadgePalette> = {
  phone: { label: 'PHONE', accent: '#64748B', bgDark: 'rgba(100,116,139,0.22)', bgLight: 'rgba(100,116,139,0.12)' },
  'local-pc': { label: 'PC', accent: '#8B5CF6', bgDark: 'rgba(139,92,246,0.22)', bgLight: 'rgba(139,92,246,0.12)' },
  gdrive: { label: 'GDRIVE', accent: '#10B981', bgDark: 'rgba(16,185,129,0.22)', bgLight: 'rgba(16,185,129,0.12)' },
  terabox: { label: 'TERABOX', accent: '#3B82F6', bgDark: 'rgba(59,130,246,0.22)', bgLight: 'rgba(59,130,246,0.12)' },
  vps: { label: 'VPS', accent: '#F59E0B', bgDark: 'rgba(245,158,11,0.22)', bgLight: 'rgba(245,158,11,0.12)' },
  s3: { label: 'S3', accent: '#F97316', bgDark: 'rgba(249,115,22,0.22)', bgLight: 'rgba(249,115,22,0.12)' },
  mega: { label: 'MEGA', accent: '#EF4444', bgDark: 'rgba(239,68,68,0.22)', bgLight: 'rgba(239,68,68,0.12)' },
  proton: { label: 'PROTON', accent: '#A855F7', bgDark: 'rgba(168,85,247,0.22)', bgLight: 'rgba(168,85,247,0.12)' },
};

export function getProviderBadge(providerId: string, isDark: boolean): { label: string; color: string; bg: string; border: string } {
  const key = String(providerId || '').toLowerCase();
  const hit = PROVIDER_BADGES[key] ??
    (key.includes('google') || key.includes('gd') ? PROVIDER_BADGES.gdrive :
     key.includes('tera') ? PROVIDER_BADGES.terabox :
     key.includes('pc') || key.includes('local') ? PROVIDER_BADGES['local-pc'] :
     { label: (key || 'CLOUD').slice(0, 8).toUpperCase(), accent: '#64748B', bgDark: 'rgba(100,116,139,0.2)', bgLight: 'rgba(100,116,139,0.1)' });
  return {
    label: hit.label,
    color: hit.accent,
    bg: isDark ? hit.bgDark : hit.bgLight,
    border: isDark ? 'rgba(255,255,255,0.14)' : 'rgba(0,0,0,0.08)',
  };
}

export function getFileTypeBadge(name: string, isDir: boolean, isDark: boolean): { label: string; color: string; bg: string } {
  if (isDir) {
    return {
      label: 'DIR',
      color: '#F59E0B',
      bg: isDark ? 'rgba(245,158,11,0.18)' : 'rgba(245,158,11,0.12)',
    };
  }
  const ext = (name.split('.').pop() || '').toLowerCase();
  if (/^(png|jpe?g|gif|webp|heic|bmp|svg)$/.test(ext)) {
    return { label: ext.toUpperCase().slice(0, 4) || 'IMG', color: '#10B981', bg: isDark ? 'rgba(16,185,129,0.18)' : 'rgba(16,185,129,0.12)' };
  }
  if (/^(mp4|mkv|mov|avi|webm|m4v)$/.test(ext)) {
    return { label: ext.toUpperCase().slice(0, 4) || 'VID', color: '#8B5CF6', bg: isDark ? 'rgba(139,92,246,0.18)' : 'rgba(139,92,246,0.12)' };
  }
  if (/^(mp3|wav|m4a|flac|ogg|aac|opus)$/.test(ext)) {
    return { label: ext.toUpperCase().slice(0, 4) || 'AUD', color: '#EC4899', bg: isDark ? 'rgba(236,72,153,0.18)' : 'rgba(236,72,153,0.12)' };
  }
  if (ext === 'pdf') {
    return { label: 'PDF', color: '#EF4444', bg: isDark ? 'rgba(239,68,68,0.18)' : 'rgba(239,68,68,0.12)' };
  }
  if (/^(zip|rar|7z|tar|gz)$/.test(ext)) {
    return { label: ext.toUpperCase().slice(0, 4), color: '#F97316', bg: isDark ? 'rgba(249,115,22,0.18)' : 'rgba(249,115,22,0.12)' };
  }
  if (/^(doc|docx|txt|md|csv|xls|xlsx|ppt|pptx|json)$/.test(ext)) {
    return { label: ext.toUpperCase().slice(0, 4), color: '#3B82F6', bg: isDark ? 'rgba(59,130,246,0.18)' : 'rgba(59,130,246,0.12)' };
  }
  return {
    label: (ext || 'FILE').toUpperCase().slice(0, 4),
    color: '#94A3B8',
    bg: isDark ? 'rgba(148,163,184,0.16)' : 'rgba(148,163,184,0.12)',
  };
}
