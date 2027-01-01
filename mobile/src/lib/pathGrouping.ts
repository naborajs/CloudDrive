export interface PathLocationInfo {
  storageLabel: string; // e.g. 'Internal Storage' | 'SD Card'
  folderPath: string;   // e.g. 'DCIM/Camera' | 'Download' | 'Root'
  topFolder: string;    // e.g. 'DCIM' | 'Download' | 'Root'
  displayLocation: string; // e.g. 'Internal Storage / DCIM / Camera'
}

export function parseDevicePathLocation(rawUri: string): PathLocationInfo {
  let clean = '';
  try {
    clean = decodeURIComponent(String(rawUri || ''));
  } catch {
    clean = String(rawUri || '');
  }
  clean = clean.replace(/^file:\/\//i, '').replace(/\\/g, '/');

  // Check Android external SD card volume ID like /storage/1234-5678/...
  const sdMatch = clean.match(/\/storage\/([0-9A-Fa-f]{4}-[0-9A-Fa-f]{4})\/?(.*)$/);
  if (sdMatch) {
    const rest = sdMatch[2].replace(/^\/+/, '');
    const segs = rest.split('/').filter(Boolean);
    const dirSegs = segs.length > 1 ? segs.slice(0, -1) : [];
    const folderPath = dirSegs.length > 0 ? dirSegs.join('/') : 'Root';
    const topFolder = dirSegs.length > 0 ? dirSegs[0] : 'Root';
    return {
      storageLabel: `SD Card (${sdMatch[1].toUpperCase()})`,
      folderPath,
      topFolder,
      displayLocation: [`SD Card (${sdMatch[1].toUpperCase()})`, ...dirSegs].join(' / '),
    };
  }

  // Standard Android Internal Storage (/storage/emulated/0/...)
  const intMatch = clean.match(/\/storage\/emulated\/\d+\/?(.*)$/i);
  if (intMatch) {
    const rest = intMatch[1].replace(/^\/+/, '');
    const segs = rest.split('/').filter(Boolean);
    const dirSegs = segs.length > 1 ? segs.slice(0, -1) : [];
    const folderPath = dirSegs.length > 0 ? dirSegs.join('/') : 'Root';
    const topFolder = dirSegs.length > 0 ? dirSegs[0] : 'Root';
    return {
      storageLabel: 'Internal Storage',
      folderPath,
      topFolder,
      displayLocation: ['Internal Storage', ...dirSegs].join(' / '),
    };
  }

  // Android SAF content URI like content://.../document/primary:Download/foo.pdf
  const safMatch = clean.match(/\/(?:document|tree)\/([^/]+)$/);
  if (safMatch && safMatch[1].includes(':')) {
    const [vol, sub = ''] = safMatch[1].split(':', 2);
    const isPrimary = vol.toLowerCase() === 'primary';
    const storageLabel = isPrimary ? 'Internal Storage' : `SD Card (${vol})`;
    const segs = sub.split('/').filter(Boolean);
    const isDocumentUri = safMatch[0].toLowerCase().includes('/document/');
    const dirSegs = isDocumentUri && segs.length > 1 ? segs.slice(0, -1) : segs;
    const folderPath = dirSegs.length > 0 ? dirSegs.join('/') : 'Root';
    return {
      storageLabel,
      folderPath,
      topFolder: dirSegs[0] || 'Root',
      displayLocation: [storageLabel, ...dirSegs].join(' / '),
    };
  }

  return {
    storageLabel: 'Device Storage',
    folderPath: 'Media',
    topFolder: 'Media',
    displayLocation: 'Device Storage / Media',
  };
}

export interface GroupedFolderSummary<T> {
  folderKey: string;      // e.g. 'Internal Storage::DCIM/Camera'
  storageLabel: string;
  folderPath: string;
  displayLocation: string;
  count: number;
  items: T[];
  previewUri?: string;
}

function folderPriorityRank(folderPath: string): number {
  const l = folderPath.toLowerCase();
  if (l.includes('camera') || l.includes('dcim')) return 1;
  if (l.includes('download')) return 2;
  if (l.includes('picture') || l.includes('screenshot')) return 3;
  if (l.includes('movie') || l.includes('video')) return 4;
  if (l.includes('document')) return 5;
  if (l.includes('whatsapp images') || l.includes('whatsapp video')) return 6;
  if (l.includes('music')) return 7;
  if (l.includes('audio') || l.includes('record') || l.includes('ringtone') || l.includes('voice')) return 9;
  return 8;
}

export function groupItemsByFolder<T extends { uri: string; mediaType?: string }>(
  items: T[]
): GroupedFolderSummary<T>[] {
  const map = new Map<string, GroupedFolderSummary<T>>();
  const locCache = new Map<string, PathLocationInfo>();
  for (const item of items) {
    // Fast-path folder cache by directory prefix (most media files share DCIM/Camera, Download, etc.)
    const slash = item.uri.lastIndexOf('/');
    const dirKey = slash > 0 ? item.uri.slice(0, slash) : item.uri;
    let info = locCache.get(dirKey);
    if (!info) {
      info = parseDevicePathLocation(item.uri);
      locCache.set(dirKey, info);
    }
    const key = `${info.storageLabel}::${info.folderPath}`;
    let group = map.get(key);
    if (!group) {
      group = {
        folderKey: key,
        storageLabel: info.storageLabel,
        folderPath: info.folderPath,
        displayLocation: info.displayLocation,
        count: 0,
        items: [],
      };
      map.set(key, group);
    }
    group.items.push(item);
    group.count += 1;
    if (!group.previewUri && (item.mediaType === 'photo' || item.mediaType === 'video')) {
      group.previewUri = item.uri;
    }
  }
  const ranked = Array.from(map.values(), (group) => ({
    group,
    rank: folderPriorityRank(group.folderPath),
  }));
  ranked.sort((a, b) => {
    const diff = a.rank - b.rank;
    if (diff !== 0) return diff;
    return a.group.folderPath.localeCompare(b.group.folderPath);
  });
  return ranked.map((entry) => entry.group);
}

export function extractSafEntryName(uri: string): string {
  try {
    const decoded = decodeURIComponent(String(uri || ''));
    const tail = decoded.split('/').pop() || decoded;
    const afterColon = tail.includes(':') ? tail.split(':').pop() || tail : tail;
    return afterColon || 'item';
  } catch {
    return 'item';
  }
}

export function isProbablySafDirectory(uri: string, name: string): boolean {
  // SAF directory URIs on Android often lack extensions and never end with typical file extensions
  if (name.startsWith('.')) return false;
  if (/\.[A-Za-z0-9]{1,8}$/.test(name)) return false;
  return uri.includes('/document/');
}
