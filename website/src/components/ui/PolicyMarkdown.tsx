import React from 'react';
import { ExternalLink } from 'lucide-react';

/**
 * Safe, zero-dependency React JSX Markdown renderer for live GitHub policy docs
 * (PRIVACY.md, SECURITY.md, TRADEMARK.md, LICENSE).
 * Never uses dangerouslySetInnerHTML — every token renders as real styled React elements.
 */

function sanitizeHref(url: string): string | null {
  const trimmed = url.trim();
  if (/^(https?:\/\/|mailto:|\/|#)/i.test(trimmed)) return trimmed;
  return null;
}

const EMOJI_SHORTCODES: Record<string, string> = {
  ':white_check_mark:': '✅',
  ':warning:': '⚠️',
  ':x:': '❌',
  ':check:': '✓',
  ':lock:': '🔒',
  ':shield:': '🛡️',
};

function expandEmojiShortcodes(text: string): string {
  return text.replace(/:[a-z0-9_+-]+:/gi, (m) => EMOJI_SHORTCODES[m.toLowerCase()] ?? m);
}

function renderInline(rawText: string, keyPrefix: string): React.ReactNode[] {
  const text = expandEmojiShortcodes(rawText);
  const nodes: React.ReactNode[] = [];
  // Matches: [label](url), **bold**, `code`, *italic*
  const re = /(\[[^\]]+\]\([^)]+\)|\*\*[^*]+\*\*|`[^`]+`|\*[^*\s][^*]*\*)/g;
  let lastIdx = 0;
  let m: RegExpExecArray | null;
  let part = 0;

  while ((m = re.exec(text)) !== null) {
    if (m.index > lastIdx) {
      nodes.push(text.slice(lastIdx, m.index));
    }
    const token = m[0];
    const key = `${keyPrefix}-${part++}`;

    if (token.startsWith('[')) {
      const lm = /^\[([^\]]+)\]\(([^)]+)\)$/.exec(token);
      if (lm) {
        const safe = sanitizeHref(lm[2]);
        if (safe) {
          const isExternal = /^https?:\/\//i.test(safe);
          nodes.push(
            <a
              key={key}
              href={safe}
              target={isExternal ? '_blank' : undefined}
              rel={isExternal ? 'noreferrer' : undefined}
              className="inline-flex items-center gap-0.5 font-medium underline underline-offset-2 transition hover:opacity-80"
              style={{ color: 'var(--primary)' }}
            >
              {lm[1]}
              {isExternal && <ExternalLink className="h-3 w-3 inline opacity-70" />}
            </a>
          );
        } else {
          nodes.push(lm[1]);
        }
      } else {
        nodes.push(token);
      }
    } else if (token.startsWith('**') && token.endsWith('**')) {
      nodes.push(
        <strong key={key} className="font-semibold" style={{ color: 'var(--fg)' }}>
          {token.slice(2, -2)}
        </strong>
      );
    } else if (token.startsWith('`') && token.endsWith('`')) {
      nodes.push(
        <code
          key={key}
          className="rounded-md px-1.5 py-0.5 text-[11px] font-mono-code font-medium"
          style={{
            background: 'var(--muted)',
            color: 'var(--fg)',
            border: '1px solid var(--border)',
          }}
        >
          {token.slice(1, -1)}
        </code>
      );
    } else if (token.startsWith('*') && token.endsWith('*')) {
      nodes.push(
        <em key={key} className="italic">
          {token.slice(1, -1)}
        </em>
      );
    } else {
      nodes.push(token);
    }

    lastIdx = m.index + token.length;
  }

  if (lastIdx < text.length) {
    nodes.push(text.slice(lastIdx));
  }
  return nodes;
}

function parseTableRow(line: string): string[] {
  return line
    .trim()
    .replace(/^\|/, '')
    .replace(/\|$/, '')
    .split('|')
    .map((c) => c.trim());
}

function isSeparatorRow(line: string): boolean {
  const cells = parseTableRow(line);
  return cells.length > 0 && cells.every((c) => /^:?-{2,}:?$/.test(c));
}

export function extractPolicyHeadings(markdown: string): { id: string; text: string }[] {
  const out: { id: string; text: string }[] = [];
  for (const rawLine of markdown.split(/\r?\n/)) {
    const m = /^##\s+(.+)$/.exec(rawLine.trim());
    if (m) {
      const text = m[1].replace(/\*\*/g, '').replace(/`/g, '').trim();
      const id = 'policy-' + text.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/(^-|-$)/g, '');
      out.push({ id, text });
    }
  }
  return out;
}

export function PolicyMarkdown({ content }: { content: string }) {
  const lines = content.split(/\r?\n/);
  const blocks: React.ReactNode[] = [];
  let i = 0;
  let k = 0;

  while (i < lines.length) {
    const raw = lines[i];
    const line = raw.trim();

    if (!line) {
      i++;
      continue;
    }

    // Fenced code blocks
    if (line.startsWith('```')) {
      const codeLines: string[] = [];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.push(lines[i]);
        i++;
      }
      i++; // skip closing ```
      blocks.push(
        <pre
          key={`code-${k++}`}
          className="rounded-xl border p-4 overflow-x-auto text-xs font-mono-code leading-relaxed"
          style={{
            borderColor: 'var(--border)',
            background: 'var(--canvas-alt)',
            color: 'var(--fg)',
          }}
        >
          {codeLines.join('\n')}
        </pre>
      );
      continue;
    }

    // Horizontal rule
    if (/^(-{3,}|\*{3,}|_{3,})$/.test(line)) {
      blocks.push(
        <hr key={`hr-${k++}`} className="my-5 border-0 border-t" style={{ borderColor: 'var(--border)' }} />
      );
      i++;
      continue;
    }

    // Headings
    const hMatch = /^(#{1,4})\s+(.+)$/.exec(line);
    if (hMatch) {
      const level = hMatch[1].length;
      const text = hMatch[2].trim();
      const clean = text.replace(/\*\*/g, '').replace(/`/g, '').trim();
      const id = 'policy-' + clean.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/(^-|-$)/g, '');

      if (level === 1) {
        blocks.push(
          <h1
            key={`h1-${k++}`}
            className="text-xl sm:text-2xl font-bold tracking-tight pb-2 border-b"
            style={{ color: 'var(--fg)', borderColor: 'var(--border)' }}
          >
            {renderInline(text, `h1i-${k}`)}
          </h1>
        );
      } else if (level === 2) {
        blocks.push(
          <h2
            id={id}
            key={`h2-${k++}`}
            className="text-base sm:text-lg font-bold tracking-tight pt-3 flex items-center gap-2 scroll-mt-4"
            style={{ color: 'var(--fg)' }}
          >
            <span className="h-4 w-1 rounded-lg shrink-0" style={{ background: 'var(--primary)' }} />
            <span>{renderInline(text, `h2i-${k}`)}</span>
          </h2>
        );
      } else {
        blocks.push(
          <h3
            key={`h3-${k++}`}
            className="text-sm font-semibold pt-2"
            style={{ color: 'var(--fg)' }}
          >
            {renderInline(text, `h3i-${k}`)}
          </h3>
        );
      }
      i++;
      continue;
    }

    // Markdown table
    if (line.includes('|') && i + 1 < lines.length && isSeparatorRow(lines[i + 1])) {
      const headers = parseTableRow(line);
      i += 2; // skip header + separator
      const rows: string[][] = [];
      while (i < lines.length && lines[i].trim().includes('|') && lines[i].trim().length > 0) {
        rows.push(parseTableRow(lines[i]));
        i++;
      }
      blocks.push(
        <div
          key={`tbl-${k++}`}
          className="rounded-xl border overflow-x-auto my-3"
          style={{ borderColor: 'var(--border)' }}
        >
          <table className="w-full text-left border-collapse text-xs">
            <thead style={{ background: 'var(--canvas-alt)' }}>
              <tr>
                {headers.map((h, hi) => (
                  <th
                    key={hi}
                    className="px-3.5 py-2.5 font-semibold border-b whitespace-nowrap"
                    style={{ borderColor: 'var(--border)', color: 'var(--fg)' }}
                  >
                    {renderInline(h, `th-${k}-${hi}`)}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.map((row, ri) => (
                <tr
                  key={ri}
                  className="border-b last:border-b-0"
                  style={{ borderColor: 'var(--border)', background: 'var(--card)' }}
                >
                  {headers.map((_, ci) => (
                    <td
                      key={ci}
                      className="px-3.5 py-2.5 align-top leading-relaxed"
                      style={{ color: 'var(--fg-muted)' }}
                    >
                      {renderInline(row[ci] ?? '', `td-${k}-${ri}-${ci}`)}
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      );
      continue;
    }

    // Blockquote / Callout
    if (line.startsWith('>')) {
      const qLines: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        qLines.push(lines[i].trim().replace(/^>\s?/, ''));
        i++;
      }
      blocks.push(
        <blockquote
          key={`bq-${k++}`}
          className="rounded-xl border-l-4 px-4 py-3 text-xs sm:text-sm leading-relaxed"
          style={{
            borderColor: 'var(--primary)',
            background: 'color-mix(in srgb, var(--primary) 7%, var(--canvas-alt))',
            color: 'var(--fg-muted)',
          }}
        >
          {qLines.map((ql, qi) => (
            <p key={qi} className={qi > 0 ? 'mt-1.5' : ''}>
              {renderInline(ql, `bqi-${k}-${qi}`)}
            </p>
          ))}
        </blockquote>
      );
      continue;
    }

    // Unordered list
    if (/^[-*+]\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^[-*+]\s+/.test(lines[i].trim())) {
        items.push(lines[i].trim().replace(/^[-*+]\s+/, ''));
        i++;
      }
      blocks.push(
        <ul key={`ul-${k++}`} className="space-y-2 pl-1 text-xs sm:text-[13px] leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
          {items.map((it, ii) => (
            <li key={ii} className="flex items-start gap-2.5">
              <span
                className="mt-2 h-1.5 w-1.5 rounded-full shrink-0"
                style={{ background: 'var(--primary)' }}
              />
              <span>{renderInline(it, `uli-${k}-${ii}`)}</span>
            </li>
          ))}
        </ul>
      );
      continue;
    }

    // Ordered list
    if (/^\d+\.\s+/.test(line)) {
      const items: string[] = [];
      while (i < lines.length && /^\d+\.\s+/.test(lines[i].trim())) {
        items.push(lines[i].trim().replace(/^\d+\.\s+/, ''));
        i++;
      }
      blocks.push(
        <ol key={`ol-${k++}`} className="space-y-2 pl-1 text-xs sm:text-[13px] leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
          {items.map((it, ii) => (
            <li key={ii} className="flex items-start gap-2.5">
              <span
                className="flex h-5 w-5 shrink-0 items-center justify-center rounded-md text-[10px] font-mono-code font-bold mt-0.5"
                style={{
                  background: 'color-mix(in srgb, var(--primary) 12%, transparent)',
                  color: 'var(--primary)',
                }}
              >
                {ii + 1}
              </span>
              <span>{renderInline(it, `oli-${k}-${ii}`)}</span>
            </li>
          ))}
        </ol>
      );
      continue;
    }

    // Standard paragraph (collect consecutive non-special lines)
    const pLines: string[] = [line];
    i++;
    while (
      i < lines.length &&
      lines[i].trim() !== '' &&
      !/^(#{1,4}\s|[-*+]\s|\d+\.\s|>|```|-{3,}|\*{3,}|\|)/.test(lines[i].trim())
    ) {
      pLines.push(lines[i].trim());
      i++;
    }
    blocks.push(
      <p key={`p-${k++}`} className="text-xs sm:text-[13px] leading-relaxed" style={{ color: 'var(--fg-muted)' }}>
        {renderInline(pLines.join(' '), `pi-${k}`)}
      </p>
    );
  }

  return <div className="space-y-3.5">{blocks}</div>;
}
