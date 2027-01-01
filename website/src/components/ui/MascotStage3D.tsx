import React, { useRef } from 'react';
import { motion, useMotionValue, useSpring, useTransform } from 'framer-motion';

interface MascotStage3DProps {
  src: string;
  alt: string;
  glowA?: string;
  glowB?: string;
  className?: string;
  imgClassName?: string;
  floatY?: number;
  floatDuration?: number;
  reducedMotion?: boolean;
  priority?: boolean;
  children?: React.ReactNode;
}

/**
 * Interactive 3D perspective mascot diorama stage.
 * Uses GPU-only spring transforms (rotateX/rotateY/translateZ) on transparent
 * studio clay 3D renders for silky 120Hz motion with zero WebGL bloat.
 */
export function MascotStage3D({
  src,
  alt,
  glowA = 'rgba(56, 189, 248, 0.28)',
  glowB = 'rgba(52, 211, 153, 0.24)',
  className = '',
  imgClassName = 'w-full max-w-[390px]',
  floatY = 12,
  floatDuration = 4.4,
  reducedMotion = false,
  priority = false,
  children,
}: MascotStage3DProps) {
  const stageRef = useRef<HTMLDivElement>(null);
  const mx = useMotionValue(0);
  const my = useMotionValue(0);

  const springX = useSpring(mx, { stiffness: 160, damping: 20, mass: 0.5 });
  const springY = useSpring(my, { stiffness: 160, damping: 20, mass: 0.5 });

  const rotateY = useTransform(springX, [-0.5, 0.5], [-13, 13]);
  const rotateX = useTransform(springY, [-0.5, 0.5], [11, -11]);
  const shiftX = useTransform(springX, [-0.5, 0.5], [-10, 10]);
  const shiftY = useTransform(springY, [-0.5, 0.5], [-8, 8]);

  const handleMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (reducedMotion || !stageRef.current) return;
    const rect = stageRef.current.getBoundingClientRect();
    mx.set((e.clientX - rect.left) / rect.width - 0.5);
    my.set((e.clientY - rect.top) / rect.height - 0.5);
  };

  const handleLeave = () => {
    mx.set(0);
    my.set(0);
  };

  return (
    <div
      ref={stageRef}
      onPointerMove={handleMove}
      onPointerLeave={handleLeave}
      style={{ perspective: 1100 }}
      className={`relative flex items-center justify-center select-none ${className}`}
    >
      {/* Layered soft pastel studio halo */}
      <div
        className="pointer-events-none absolute h-[74%] w-[74%] rounded-full blur-[68px]"
        style={{ background: `radial-gradient(circle at 38% 35%, ${glowA}, ${glowB} 60%, transparent 80%)` }}
      />
      {/* Crisp subtle studio ring backdrop */}
      <div
        className="pointer-events-none absolute h-[76%] w-[76%] max-h-[400px] max-w-[400px] rounded-full border border-dashed opacity-25"
        style={{ borderColor: 'var(--primary)' }}
      />

      {/* 3D Tilted Layer Group */}
      <motion.div
        style={reducedMotion ? undefined : { rotateX, rotateY, transformStyle: 'preserve-3d' }}
        className="relative flex w-full items-center justify-center"
      >
        {/* Grounded soft ambient shadow */}
        <motion.div
          animate={
            reducedMotion
              ? undefined
              : { scale: [1, 0.9, 1], opacity: [0.22, 0.14, 0.22] }
          }
          transition={{ duration: floatDuration, repeat: Infinity, ease: 'easeInOut' }}
          className="pointer-events-none absolute bottom-3 h-7 w-[58%] max-w-[260px] rounded-full blur-xl"
          style={{ background: '#1E3A8A' }}
        />

        {/* Floating Clay 3D Cloud Otter Sprite */}
        <motion.img
          src={src}
          alt={alt}
          loading={priority ? 'eager' : 'lazy'}
          draggable={false}
          style={
            reducedMotion
              ? { filter: 'drop-shadow(0 22px 34px rgba(15, 23, 42, 0.14))' }
              : {
                  x: shiftX,
                  y: shiftY,
                  translateZ: 36,
                  filter: 'drop-shadow(0 24px 36px rgba(15, 23, 42, 0.15))',
                }
          }
          animate={
            reducedMotion
              ? undefined
              : {
                  y: [0, -floatY, 0],
                  rotate: [0, 1.4, -0.8, 0],
                }
          }
          transition={{ duration: floatDuration, repeat: Infinity, ease: 'easeInOut' }}
          className={`relative z-10 h-auto object-contain pointer-events-none ${imgClassName}`}
        />

        {/* Optional floating parallax badges/orbiting chips */}
        {children}
      </motion.div>
    </div>
  );
}
