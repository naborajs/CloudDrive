import { useEffect, useState } from 'react';

export type GpuTier = 'high' | 'balanced' | 'low' | 'none';

export interface DeviceTierInfo {
  gpuTier: GpuTier;
  webglSupported: boolean;
  reducedMotion: boolean;
  isMobile: boolean;
}

function detectWebGL(): boolean {
  try {
    const canvas = document.createElement('canvas');
    return !!(
      window.WebGLRenderingContext &&
      (canvas.getContext('webgl2') || canvas.getContext('webgl') || canvas.getContext('experimental-webgl'))
    );
  } catch {
    return false;
  }
}

export function useDeviceTier(): DeviceTierInfo {
  const [info, setInfo] = useState<DeviceTierInfo>({
    gpuTier: 'balanced',
    webglSupported: true,
    reducedMotion: false,
    isMobile: false,
  });

  useEffect(() => {
    const webglSupported = detectWebGL();
    const reducedMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
    const isMobile = window.innerWidth < 768 || /Mobi|Android/i.test(navigator.userAgent);
    const cores = navigator.hardwareConcurrency ?? 4;
    const mem = (navigator as Navigator & { deviceMemory?: number }).deviceMemory ?? 4;

    let gpuTier: GpuTier = 'balanced';
    if (!webglSupported) gpuTier = 'none';
    else if (reducedMotion || isMobile || cores <= 2 || mem <= 2) gpuTier = 'low';
    else if (cores >= 6 && mem >= 8) gpuTier = 'high';

    setInfo({ gpuTier, webglSupported, reducedMotion, isMobile });
  }, []);

  return info;
}
