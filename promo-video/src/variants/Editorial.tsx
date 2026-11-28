// Variant G (Editorial): Light, airy, Apple-editorial App Store preview inspired by clean modern
// motion design — pure white canvas, glowing luminous horizon dome rising below, calm uniform
// sans + italic serif typography with inline pills, minimal step indicator, and real light-mode
// app footage framed in a sleek floating device showcase with smooth zoom focus.
import {loadFont as loadSerif} from '@remotion/google-fonts/CormorantGaramond';
import {loadFont as loadSans} from '@remotion/google-fonts/Inter';
import {Audio} from '@remotion/media';
import type {CSSProperties} from 'react';
import {AbsoluteFill, Easing, interpolate, Sequence, spring, staticFile, useCurrentFrame, useVideoConfig} from 'remotion';
import {Footage, type Zoom} from '../components/Footage';
import {Lock} from '../components/Motion';
import {appName, copy, footageFrames, FPS, type Locale, type Segment, win} from '../data';

const {fontFamily: sansFont} = loadSans('normal', {
  weights: ['400', '500', '600', '700'],
  subsets: ['latin', 'cyrillic'],
});

const {fontFamily: serifFont} = loadSerif('italic', {
  weights: ['600'],
  subsets: ['latin', 'cyrillic'],
});

const clamp = {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'} as const;
const easeOut = Easing.out(Easing.cubic);
const easeInOut = Easing.inOut(Easing.cubic);

const OVERLAP = 10; // smooth crossfade between app scenes
const PIECE_FADE = 4;

type HorizonTheme = 'emerald' | 'sapphire' | 'amber' | 'teal';

type HorizonPalette = {
  base: string;
  mid: string;
  glowA: string;
  glowB: string;
  rim: string;
  accent: string;
};

const PALETTES: Record<HorizonTheme, HorizonPalette> = {
  emerald: {
    base: '#052E24',
    mid: '#0D6E52',
    glowA: 'rgba(52, 211, 153, 0.92)',
    glowB: 'rgba(14, 165, 233, 0.55)',
    rim: 'rgba(167, 243, 208, 0.72)',
    accent: '#118B5F',
  },
  sapphire: {
    base: '#0B2545',
    mid: '#145DA0',
    glowA: 'rgba(56, 189, 248, 0.92)',
    glowB: 'rgba(45, 212, 191, 0.60)',
    rim: 'rgba(186, 230, 253, 0.75)',
    accent: '#1D6FE2',
  },
  amber: {
    base: '#431807',
    mid: '#B45309',
    glowA: 'rgba(251, 191, 36, 0.88)',
    glowB: 'rgba(249, 115, 22, 0.62)',
    rim: 'rgba(254, 243, 199, 0.75)',
    accent: '#C26709',
  },
  teal: {
    base: '#063231',
    mid: '#0F766E',
    glowA: 'rgba(45, 212, 191, 0.90)',
    glowB: 'rgba(34, 197, 94, 0.65)',
    rim: 'rgba(153, 246, 228, 0.72)',
    accent: '#0E8A63',
  },
};

type Beat = {
  /** Frame relative to scene start when this headline beat starts. */
  from: number;
  /** Lines of tokens: plain, *italic serif*, **color accent**, [logo], [even]. */
  lines: string[];
};

type Callout = {
  from: number;
  to: number;
  text: string;
  icon: 'sparkle' | 'even';
  /** Y position in composition px, floating gracefully over top edge of the phone frame. */
  y: number;
};

type ShowcaseScene = {
  kind: 'app';
  step: number; // 1..4
  theme: HorizonTheme;
  segs: Segment[];
  frames: number;
  beats: Beat[];
  zoom?: Zoom;
  callout?: Callout;
  bubbleAt?: number;
  sparkleAt?: number;
};

type ClosingScene = {
  kind: 'end';
  theme: HorizonTheme;
  frames: number;
};

type EditorialScene = ShowcaseScene | ClosingScene;

const editorialCopy: Record<
  Locale,
  {
    s1a: string[];
    s1b: string[];
    s2a: string[];
    s2b: string[];
    s2callout: string;
    s3a: string[];
    s3b: string[];
    s4a: string[];
    s4b: string[];
    s4callout: string;
    endTagline: string;
    evenPill: string;
  }
> = {
  ru: {
    s1a: ['[logo]', 'Помните, кто *что* подарил'],
    s1b: ['Вся история подарков', 'на одном *экране*'],
    s2a: ['Запишите подарок', 'за пару *секунд*'],
    s2b: ['Значок и **цена**', 'подставятся *сами*'],
    s2callout: 'Автоиконка и оценка цены',
    s3a: ['У каждого человека', 'своя *история*'],
    s3b: ['Что дарили **вам**', 'и что дарили *вы*'],
    s4a: ['Баланс подарков', 'виден *сразу*'],
    s4b: ['Никаких догадок —', 'всё [even]'],
    s4callout: 'Баланс по каждому',
    endTagline: 'Каждый подарок — *на счету*',
    evenPill: 'Поровну',
  },
  en: {
    s1a: ['[logo]', 'Never forget who gave *what*'],
    s1b: ['Every gift you give', 'or get, in *one place*'],
    s2a: ['Log a gift', 'in just *seconds*'],
    s2b: ['Icon and **price**', 'fill in *automatically*'],
    s2callout: 'Auto icon & price estimate',
    s3a: ['Every person gets', 'their own *history*'],
    s3b: ['What you **received**', 'and what you *gave*'],
    s4a: ['See how giving', '*balances out*'],
    s4b: ['Clear at a glance —', 'always [even]'],
    s4callout: 'Clear balance per person',
    endTagline: 'Every gift, *remembered*',
    evenPill: 'Even',
  },
};

const parseTokens = (text: string): string[] => text.match(/\*\*[^*]+\*\*|\*[^*]+\*|\[[^\]]+\]|\S+/g) ?? [];

export const editorialPlan = (locale: Locale) => {
  const en = locale === 'en';
  const c = editorialCopy[locale];

  // 1. Overview (light/home): gentle journal scroll
  const homeSegs: Segment[] = [win('home', 1.1, 6.8, 1.25, 0)];
  const homeFrames = footageFrames(homeSegs, PIECE_FADE);

  // 2. Smart Add (light/add): clean sheet without keyboard -> icon + price appear -> filled form -> saved in journal
  const addSegs: Segment[] = en
    ? [
        win('add', 9.0, 14.4, 1.55, 0), // typing "Scented candle", candle icon pops in
        win('add', 16.2, 17.2, 0.85, 4), // clean hold with icon + "≈ $20" (skips keyboard flash)
        win('add', 25.5, 26.5, 0.95, 5), // filled Anton -> Marina, green Save
        win('add', 29.3, 31.6, 1.25, 5), // save settles, new row at top
      ]
    : [
        win('add', 6.0, 13.5, 2.0, 0), // typing "Ароматическая свеча", icon + "≈ 500 ₽" pop in
        win('add', 15.3, 16.1, 0.85, 4), // clean hold with icon + "≈ 500 ₽" (skips keyboard flash)
        win('add', 23.5, 24.45, 0.95, 5), // filled Антон -> Марина, green Сохранить
        win('add', 27.9, 30.2, 1.25, 5), // save settles, new row at top
      ];
  const addFrames = footageFrames(addSegs, PIECE_FADE);
  const suggestFrame = Math.round(addFrames * 0.44);

  // 3. Person History (light/person): People list -> Anton -> Received -> Given -> All
  const personSegs: Segment[] = [
    win('person', 3.6, 5.1, 1.25, 0), // People list -> open Anton
    win('person', 5.1, 12.2, 1.55, 0), // Received / Given / All filter showcase
  ];
  const personFrames = footageFrames(personSegs, PIECE_FADE);

  // 4. Insights & Balance (light/insights): opens directly on Insights -> smooth scroll to "Even" & compare bar
  const insightsSegs: Segment[] = [win('insights', 3.3, 10.2, 1.25, 0)];
  const insightsFrames = footageFrames(insightsSegs, PIECE_FADE);

  const scenes: EditorialScene[] = [
    {
      kind: 'app',
      step: 1,
      theme: 'emerald',
      segs: homeSegs,
      frames: homeFrames,
      beats: [
        {from: 4, lines: c.s1a},
        {from: Math.round(homeFrames * 0.5), lines: c.s1b},
      ],
      zoom: (f) => ({
        scale: interpolate(f, [0, homeFrames], [1.0, 1.03], clamp),
        x: 0.5,
        y: 0.35,
      }),
    },
    {
      kind: 'app',
      step: 2,
      theme: 'sapphire',
      segs: addSegs,
      frames: addFrames,
      beats: [
        {from: 4, lines: c.s2a},
        {from: suggestFrame - 8, lines: c.s2b},
      ],
      // Gentle emphasis on the Add Gift sheet while typing & suggesting icon/price, zero edge clipping
      zoom: (f) => {
        const zIn = interpolate(f, [14, 34], [1.0, 1.06], {...clamp, easing: easeInOut});
        const zOut = interpolate(f, [addFrames - 52, addFrames - 30], [1.06, 1.0], {...clamp, easing: easeInOut});
        const scale = f < addFrames - 52 ? zIn : zOut;
        return {scale, x: 0.5, y: 0.65};
      },
      callout: {
        from: suggestFrame,
        to: addFrames - 42,
        text: c.s2callout,
        icon: 'sparkle',
        y: 372,
      },
      bubbleAt: suggestFrame,
    },
    {
      kind: 'app',
      step: 3,
      theme: 'amber',
      segs: personSegs,
      frames: personFrames,
      beats: [
        {from: 4, lines: c.s3a},
        {from: Math.round(personFrames * 0.44), lines: c.s3b},
      ],
      zoom: (f) => ({
        scale: interpolate(f, [24, 54, personFrames], [1.0, 1.045, 1.03], {...clamp, easing: easeInOut}),
        x: 0.5,
        y: 0.52,
      }),
    },
    {
      kind: 'app',
      step: 4,
      theme: 'teal',
      segs: insightsSegs,
      frames: insightsFrames,
      beats: [
        {from: 4, lines: c.s4a},
        {from: Math.round(insightsFrames * 0.44), lines: c.s4b},
      ],
      zoom: (f) => ({
        scale: interpolate(f, [Math.round(insightsFrames * 0.4), insightsFrames - 18], [1.0, 1.06], {...clamp, easing: easeInOut}),
        x: 0.5,
        y: 0.6,
      }),
      sparkleAt: Math.round(insightsFrames * 0.5),
    },
    {
      kind: 'end',
      theme: 'emerald',
      frames: 108,
    },
  ];

  const starts: number[] = [];
  let cursor = 0;
  scenes.forEach((s, i) => {
    const from = i === 0 ? 0 : cursor - OVERLAP;
    starts.push(from);
    cursor = from + s.frames;
  });

  return {scenes, starts, total: cursor};
};

export const Editorial = ({locale}: {locale: Locale}) => {
  const p = editorialPlan(locale);
  const frame = useCurrentFrame();

  // Determine active step and active horizon theme smoothly
  const activeIdx = p.scenes.reduce((acc, _s, i) => (frame >= p.starts[i] ? i : acc), 0);
  const currentScene = p.scenes[activeIdx];
  const currentStep = currentScene.kind === 'app' ? currentScene.step : 5;
  const endStart = p.starts[p.scenes.length - 1];
  const stepperOpacity = interpolate(frame, [0, 12, endStart - 4, endStart + 10], [0, 1, 1, 0], clamp);

  return (
    <AbsoluteFill style={{backgroundColor: '#FFFFFF', fontFamily: sansFont, overflow: 'hidden'}}>
      {/* Smoothly cross-fading luminous aurora horizon dome at bottom of canvas */}
      {p.scenes.map((scene, i) => {
        const start = p.starts[i];
        const nextStart = p.starts[i + 1];
        const fadeIn = i === 0 ? interpolate(frame, [0, 18], [0, 1], clamp) : interpolate(frame, [start - 4, start + 14], [0, 1], clamp);
        const fadeOut = nextStart === undefined ? 1 : interpolate(frame, [nextStart - 2, nextStart + 14], [1, 0], clamp);
        const op = fadeIn * fadeOut;
        if (op <= 0.005) return null;
        return (
          <LuminousHorizon
            key={`h-${i}`}
            palette={PALETTES[scene.theme]}
            opacity={op}
            elevated={scene.kind === 'end'}
            frame={frame}
          />
        );
      })}

      {/* Minimal top step indicator (1-2-3-4) */}
      {stepperOpacity > 0.01 && <ProgressStepper currentStep={currentStep} opacity={stepperOpacity} />}

      {/* App showcase scenes & closing scene */}
      {p.scenes.map((scene, i) => (
        <Sequence key={`sc-${i}`} from={p.starts[i]} durationInFrames={scene.frames} name={scene.kind === 'app' ? `step-${scene.step}` : 'end'}>
          {scene.kind === 'app' ? (
            <AppShowcaseScene scene={scene} locale={locale} isFirst={i === 0} />
          ) : (
            <EditorialEndCard locale={locale} frames={scene.frames} />
          )}
        </Sequence>
      ))}

      {/* Subtle tactile SFX synced to scene transitions, progress ticks, and payoffs */}
      {p.scenes.map((scene, i) => {
        const start = p.starts[i];
        return (
          <span key={`sfx-${i}`}>
            {i > 0 && (
              <Sequence from={start + 1} layout="none">
                <Audio src={staticFile('sfx-whoosh.wav')} volume={0.34} />
              </Sequence>
            )}
            {scene.kind === 'app' && i > 0 && (
              <Sequence from={start + 4} layout="none">
                <Audio src={staticFile('sfx-tick.wav')} volume={0.38} />
              </Sequence>
            )}
            {scene.kind === 'app' && scene.bubbleAt !== undefined && (
              <Sequence from={start + scene.bubbleAt} layout="none">
                <Audio src={staticFile('sfx-bubble.wav')} volume={0.55} />
              </Sequence>
            )}
            {scene.kind === 'app' && scene.sparkleAt !== undefined && (
              <Sequence from={start + scene.sparkleAt} layout="none">
                <Audio src={staticFile('sfx-sparkle.wav')} volume={0.48} />
              </Sequence>
            )}
            {scene.kind === 'end' && (
              <Sequence from={start + 10} layout="none">
                <Audio src={staticFile('sfx-sparkle.wav')} volume={0.42} />
              </Sequence>
            )}
          </span>
        );
      })}

      {/* Warm modern soundtrack */}
      <Audio
        src={staticFile('music-editorial.wav')}
        volume={(f) => interpolate(f, [0, 12, p.total - 36, p.total], [0, 0.78, 0.78, 0], clamp)}
      />
    </AbsoluteFill>
  );
};

/** Large curved luminous aurora horizon dome rising gently from the lower canvas, like the reference reel. */
const LuminousHorizon = ({
  palette,
  opacity,
  elevated,
  frame,
}: {
  palette: HorizonPalette;
  opacity: number;
  elevated: boolean;
  frame: number;
}) => {
  const driftX = Math.sin(frame / 42) * 55;
  const driftY = Math.cos(frame / 55) * 24;
  const top = elevated ? 1160 : 810;
  return (
    <AbsoluteFill style={{opacity, pointerEvents: 'none'}}>
      {/* Soft ambient light spill onto the white canvas above the dome */}
      <div
        style={{
          position: 'absolute',
          left: -180,
          right: -180,
          top: top - 160,
          height: 360,
          background: `radial-gradient(ellipse 65% 55% at 50% 65%, ${palette.glowA.replace('0.92', '0.22').replace('0.90', '0.22').replace('0.88', '0.20')} 0%, rgba(255,255,255,0) 72%)`,
          filter: 'blur(26px)',
        }}
      />
      {/* Main curved horizon sphere */}
      <div
        style={{
          position: 'absolute',
          width: 1760,
          height: 1760,
          left: (886 - 1760) / 2,
          top,
          borderRadius: '50%',
          overflow: 'hidden',
          background: `radial-gradient(circle at 50% 24%, ${palette.mid} 0%, ${palette.base} 56%)`,
          boxShadow: `inset 0 18px 65px ${palette.rim}, 0 -18px 70px ${palette.glowA.replace('0.92', '0.26').replace('0.90', '0.26').replace('0.88', '0.24')}`,
        }}
      >
        {/* Drifting aurora light ribbon 1 */}
        <div
          style={{
            position: 'absolute',
            left: 160 + driftX,
            top: -120 + driftY,
            width: 1380,
            height: 620,
            borderRadius: '50%',
            background: `radial-gradient(ellipse 60% 45% at 50% 45%, ${palette.glowA} 0%, rgba(255,255,255,0) 70%)`,
            filter: 'blur(52px)',
            transform: 'rotate(-7deg)',
          }}
        />
        {/* Drifting aurora light ribbon 2 */}
        <div
          style={{
            position: 'absolute',
            left: 340 - driftX * 0.8,
            top: 90 - driftY,
            width: 1180,
            height: 540,
            borderRadius: '50%',
            background: `radial-gradient(ellipse 55% 42% at 50% 50%, ${palette.glowB} 0%, rgba(255,255,255,0) 72%)`,
            filter: 'blur(60px)',
            transform: 'rotate(9deg)',
          }}
        />
        {/* Bright specular horizon highlight right along the upper arc */}
        <div
          style={{
            position: 'absolute',
            left: 410 + driftX * 0.4,
            top: -40,
            width: 940,
            height: 170,
            borderRadius: '50%',
            background: `radial-gradient(ellipse 60% 55% at 50% 40%, rgba(255,255,255,0.58) 0%, rgba(255,255,255,0) 74%)`,
            filter: 'blur(24px)',
          }}
        />
      </div>
    </AbsoluteFill>
  );
};

/** Crisp 1-2-3-4 top progress pill stepper, echoing the reference reel's clean rhythm. */
const ProgressStepper = ({currentStep, opacity}: {currentStep: number; opacity: number}) => {
  const steps = [1, 2, 3, 4];
  return (
    <div
      style={{
        position: 'absolute',
        top: 82,
        left: 0,
        right: 0,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        opacity,
        zIndex: 30,
      }}
    >
      {steps.map((s, idx) => {
        const done = s < currentStep;
        const active = s === currentStep;
        return (
          <div key={s} style={{display: 'flex', alignItems: 'center'}}>
            <div
              style={{
                width: 30,
                height: 30,
                borderRadius: '50%',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                fontSize: 15,
                fontWeight: 600,
                backgroundColor: done ? '#111827' : active ? '#159A67' : '#E5E7EB',
                color: done || active ? '#FFFFFF' : '#6B7280',
                boxShadow: active ? '0 0 0 6px rgba(21, 154, 103, 0.16)' : undefined,
              }}
            >
              {done ? (
                <svg width={14} height={14} viewBox="0 0 16 16" fill="none">
                  <path d="M3.5 8.5L6.5 11.5L12.5 4.5" stroke="#FFFFFF" strokeWidth={2.2} strokeLinecap="round" strokeLinejoin="round" />
                </svg>
              ) : (
                s
              )}
            </div>
            {idx < steps.length - 1 && (
              <div
                style={{
                  width: 30,
                  height: 2,
                  backgroundColor: done ? '#111827' : '#E5E7EB',
                  margin: '0 4px',
                }}
              />
            )}
          </div>
        );
      })}
    </div>
  );
};

/** One editorial showcase scene: calm headline beats in top third + sleek floating light-mode iPhone below. */
const AppShowcaseScene = ({
  scene,
  locale,
  isFirst,
}: {
  scene: ShowcaseScene;
  locale: Locale;
  isFirst: boolean;
}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();
  const palette = PALETTES[scene.theme];

  // Smooth scene entrance & exit
  const enterP = isFirst
    ? spring({frame, fps, config: {damping: 22, mass: 0.9}})
    : interpolate(frame, [0, OVERLAP + 4], [0, 1], {...clamp, easing: easeOut});
  const exitP = interpolate(frame, [scene.frames - OVERLAP, scene.frames], [0, 1], {...clamp, easing: easeInOut});

  const phoneOpacity = (isFirst ? interpolate(frame, [0, 12], [0, 1], clamp) : interpolate(frame, [0, OVERLAP], [0, 1], clamp)) * (1 - exitP);
  const phoneY = (1 - enterP) * 58 + exitP * -28;
  const phoneScale = interpolate(enterP, [0, 1], [0.955, 1]) - exitP * 0.025;
  const gentleTilt = Math.sin(frame / 48) * 0.65;

  // Phone frame geometry: exact 1206:2622 iPhone 17 Pro screen ratio inside sleek thin bezel
  const screenW = 636;
  const screenH = Math.round((screenW * 2622) / 1206); // 1383
  const bezel = 12;

  return (
    <AbsoluteFill>
      {/* Upper third: editorial headlines with smooth beat-to-beat blur swap */}
      <div
        style={{
          position: 'absolute',
          top: 130,
          left: 44,
          right: 44,
          height: 226,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          opacity: 1 - exitP,
          zIndex: 20,
        }}
      >
        {scene.beats.map((beat, bi) => {
          const nextBeat = scene.beats[bi + 1];
          const outStart = nextBeat ? nextBeat.from - 6 : scene.frames - OVERLAP;
          const outEnd = nextBeat ? nextBeat.from + 2 : scene.frames;
          if (frame < beat.from - 2 || frame > outEnd + 2) return null;
          const beatOut = interpolate(frame, [outStart, outEnd], [0, 1], {...clamp, easing: easeInOut});
          return (
            <HeadlineBlock
              key={bi}
              lines={beat.lines}
              localFrame={frame - beat.from}
              exit={beatOut}
              accent={palette.accent}
              locale={locale}
            />
          );
        })}
      </div>

      {/* Optional floating frosted callout tag above the phone (like the pills in the reference reel) */}
      {scene.callout && frame >= scene.callout.from - 2 && frame <= scene.callout.to + 12 && (
        <FloatingCallout callout={scene.callout} frame={frame} />
      )}

      {/* Lower two-thirds: sleek floating iPhone frame showing real light-mode app footage */}
      <div
        style={{
          position: 'absolute',
          left: (886 - (screenW + bezel * 2)) / 2,
          top: 448,
          width: screenW + bezel * 2,
          height: screenH + bezel * 2,
          opacity: phoneOpacity,
          transform: `perspective(1600px) translateY(${phoneY}px) scale(${phoneScale}) rotateY(${gentleTilt}deg)`,
          transformOrigin: '50% 45%',
          zIndex: 10,
        }}
      >
        {/* Outer sleek titanium/graphite bezel with layered soft studio shadow */}
        <div
          style={{
            width: '100%',
            height: '100%',
            borderRadius: 68,
            padding: bezel,
            background: 'linear-gradient(145deg, #272A30 0%, #14171C 52%, #2B2F36 100%)',
            boxShadow: [
              '0 42px 95px rgba(9, 18, 30, 0.34)',
              '0 14px 32px rgba(9, 18, 30, 0.20)',
              'inset 0 1.5px 2px rgba(255, 255, 255, 0.32)',
              '0 0 0 1px rgba(255, 255, 255, 0.22)',
            ].join(', '),
            boxSizing: 'border-box',
          }}
        >
          {/* Inner screen mask */}
          <div
            style={{
              position: 'relative',
              width: '100%',
              height: '100%',
              borderRadius: 56,
              overflow: 'hidden',
              backgroundColor: '#F2F2F7',
            }}
          >
            <Footage segs={scene.segs} theme="light" locale={locale} overlap={PIECE_FADE} zoom={scene.zoom} />
          </div>
        </div>
      </div>
    </AbsoluteFill>
  );
};

/** Calm, uniform-size editorial headline with word-by-word blur-to-sharp entrance, italic serif & inline pills. */
const HeadlineBlock = ({
  lines,
  localFrame,
  exit,
  accent,
  locale,
}: {
  lines: string[];
  localFrame: number;
  exit: number;
  accent: string;
  locale: Locale;
}) => {
  const {fps} = useVideoConfig();
  let wordIndex = 0;

  return (
    <div
      style={{
        position: 'absolute',
        inset: 0,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 6,
        opacity: 1 - exit,
        transform: `translateY(${-exit * 14}px)`,
        filter: exit > 0.02 ? `blur(${exit * 6}px)` : undefined,
      }}
    >
      {lines.map((line, li) => {
        const tokens = parseTokens(line);
        return (
          <div
            key={li}
            style={{
              display: 'flex',
              flexWrap: 'nowrap',
              alignItems: 'center',
              justifyContent: 'center',
              gap: '0.24em',
              fontSize: 48,
              fontWeight: 500,
              letterSpacing: '-0.028em',
              lineHeight: 1.18,
              color: '#111827',
              textAlign: 'center',
            }}
          >
            {tokens.map((tok, ti) => {
              const delay = wordIndex++ * 3;
              const s = spring({frame: localFrame - delay, fps, config: {damping: 22, mass: 0.75}});
              const op = interpolate(localFrame - delay, [0, 8], [0, 1], clamp);
              const blur = interpolate(op, [0, 1], [7, 0]);
              const ty = interpolate(s, [0, 1], [16, 0]);
              const baseStyle: CSSProperties = {
                display: 'inline-flex',
                alignItems: 'center',
                opacity: op,
                transform: `translateY(${ty}px)`,
                filter: blur > 0.2 ? `blur(${blur.toFixed(1)}px)` : undefined,
              };

              if (tok === '[logo]') {
                return (
                  <span key={ti} style={{...baseStyle, marginBottom: 8}}>
                    <InlineLogoPill locale={locale} />
                  </span>
                );
              }
              if (tok === '[even]') {
                return (
                  <span key={ti} style={baseStyle}>
                    <InlineEvenPill label={editorialCopy[locale].evenPill} />
                  </span>
                );
              }
              if (tok.startsWith('**') && tok.endsWith('**')) {
                const clean = tok.slice(2, -2);
                return (
                  <span key={ti} style={{...baseStyle, color: accent, fontWeight: 600}}>
                    {clean}
                  </span>
                );
              }
              if (tok.startsWith('*') && tok.endsWith('*')) {
                const clean = tok.slice(1, -1);
                return (
                  <span
                    key={ti}
                    style={{
                      ...baseStyle,
                      fontFamily: serifFont,
                      fontStyle: 'italic',
                      fontWeight: 600,
                      fontSize: 60,
                      lineHeight: 0.96,
                      letterSpacing: '-0.01em',
                      color: '#111827',
                      paddingRight: 4,
                    }}
                  >
                    {clean}
                  </span>
                );
              }
              return (
                <span key={ti} style={baseStyle}>
                  {tok}
                </span>
              );
            })}
          </div>
        );
      })}
    </div>
  );
};

/** Sleek inline brand pill like the [GitHub] pill in the reference reel. */
const InlineLogoPill = ({locale}: {locale: Locale}) => (
  <span
    style={{
      display: 'inline-flex',
      alignItems: 'center',
      gap: 12,
      padding: '10px 24px 10px 16px',
      borderRadius: 999,
      backgroundColor: '#12161C',
      color: '#FFFFFF',
      fontSize: 30,
      fontWeight: 600,
      letterSpacing: '-0.02em',
      boxShadow: '0 10px 26px rgba(18, 22, 28, 0.18)',
    }}
  >
    <MiniMark size={28} />
    {appName[locale]}
  </span>
);

/** Sleek inline warm amber pill echoing WhoGaveWhat's real "Even" badge. */
const InlineEvenPill = ({label}: {label: string}) => (
  <span
    style={{
      display: 'inline-flex',
      alignItems: 'center',
      gap: 10,
      padding: '6px 24px',
      borderRadius: 999,
      backgroundColor: '#FEF3C7',
      border: '2px solid rgba(217, 119, 6, 0.25)',
      color: '#92400E',
      fontSize: 44,
      fontWeight: 600,
      letterSpacing: '-0.02em',
      boxShadow: '0 8px 22px rgba(217, 119, 6, 0.15)',
    }}
  >
    {label}
    <span style={{fontSize: 38}}>🤝</span>
  </span>
);

/** Crisp vector mini-mark (white up-triangle + emerald down-triangle). */
const MiniMark = ({size}: {size: number}) => (
  <svg width={size} height={size} viewBox="200 220 624 690" style={{display: 'block'}}>
    <polygon points="240,544 688,544 464,244" fill="#FFFFFF" />
    <polygon points="336,584 784,584 560,884" fill="#2DD49A" />
  </svg>
);

/** Delicate frosted glass callout tag floating smoothly over the top edge of the device showcase. */
const FloatingCallout = ({callout, frame}: {callout: Callout; frame: number}) => {
  const {fps} = useVideoConfig();
  const enter = spring({frame: frame - callout.from, fps, config: {damping: 18, mass: 0.7}});
  const exit = interpolate(frame, [callout.to, callout.to + 10], [0, 1], {...clamp, easing: easeInOut});
  const op = interpolate(frame - callout.from, [0, 8], [0, 1], clamp) * (1 - exit);
  return (
    <div
      style={{
        position: 'absolute',
        top: callout.y,
        left: 0,
        right: 0,
        display: 'flex',
        justifyContent: 'center',
        zIndex: 25,
        opacity: op,
        transform: `translateY(${interpolate(enter, [0, 1], [18, 0]) - exit * 10}px) scale(${interpolate(enter, [0, 1], [0.92, 1])})`,
      }}
    >
      <div
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: 10,
          padding: '12px 24px',
          borderRadius: 999,
          backgroundColor: 'rgba(255, 255, 255, 0.94)',
          border: '1.5px solid rgba(15, 23, 42, 0.08)',
          boxShadow: '0 14px 36px rgba(15, 23, 42, 0.14), 0 2px 8px rgba(15, 23, 42, 0.06)',
          fontSize: 25,
          fontWeight: 600,
          color: '#111827',
          letterSpacing: '-0.015em',
        }}
      >
        <svg width={20} height={20} viewBox="0 0 24 24" fill="none">
          <path
            d="M12 2L14.6 9.4L22 12L14.6 14.6L12 22L9.4 14.6L2 12L9.4 9.4L12 2Z"
            fill="#1D6FE2"
          />
        </svg>
        {callout.text}
      </div>
    </div>
  );
};

/** Clean, luminous closing card matching the airy aesthetic of the entire video. */
const EditorialEndCard = ({locale, frames}: {locale: Locale; frames: number}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();

  const iconS = spring({frame: frame - 4, fps, config: {damping: 18, mass: 0.85}});
  const titleS = spring({frame: frame - 12, fps, config: {damping: 22, mass: 0.8}});
  const tagS = spring({frame: frame - 20, fps, config: {damping: 22, mass: 0.8}});
  const pillOp = interpolate(frame, [28, 42], [0, 1], clamp);
  const drift = interpolate(frame, [0, frames], [1.0, 1.03], clamp);
  const c = editorialCopy[locale];

  return (
    <AbsoluteFill
      style={{
        alignItems: 'center',
        justifyContent: 'center',
        paddingBottom: 340,
      }}
    >
      <div
        style={{
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          gap: 28,
          transform: `scale(${drift})`,
        }}
      >
        {/* Elevated iOS App Icon squircle */}
        <div
          style={{
            width: 172,
            height: 172,
            borderRadius: 40,
            background: 'linear-gradient(160deg, #1A212B 0%, #0E1217 100%)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            boxShadow: '0 26px 60px rgba(15, 23, 42, 0.22), 0 6px 18px rgba(15, 23, 42, 0.12), inset 0 1.5px 2px rgba(255,255,255,0.2)',
            opacity: interpolate(frame, [2, 12], [0, 1], clamp),
            transform: `translateY(${interpolate(iconS, [0, 1], [28, 0])}px) scale(${interpolate(iconS, [0, 1], [0.86, 1])})`,
          }}
        >
          <MiniMark size={108} />
        </div>

        {/* App name */}
        <div
          style={{
            fontSize: 64,
            fontWeight: 600,
            letterSpacing: '-0.03em',
            color: '#111827',
            textAlign: 'center',
            opacity: interpolate(frame, [10, 20], [0, 1], clamp),
            transform: `translateY(${interpolate(titleS, [0, 1], [20, 0])}px)`,
            filter: `blur(${interpolate(frame, [10, 20], [6, 0], clamp)}px)`,
          }}
        >
          {appName[locale]}
        </div>

        {/* Editorial tagline with italic serif payoff */}
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            justifyContent: 'center',
            alignItems: 'baseline',
            gap: '0.24em',
            fontSize: 42,
            fontWeight: 400,
            color: '#4B5563',
            letterSpacing: '-0.02em',
            textAlign: 'center',
            maxWidth: 740,
            opacity: interpolate(frame, [18, 28], [0, 1], clamp),
            transform: `translateY(${interpolate(tagS, [0, 1], [18, 0])}px)`,
          }}
        >
          {parseTokens(c.endTagline).map((tok, i) =>
            tok.startsWith('*') && tok.endsWith('*') ? (
              <span
                key={i}
                style={{
                  fontFamily: serifFont,
                  fontStyle: 'italic',
                  fontWeight: 600,
                  fontSize: 54,
                  color: '#118B5F',
                }}
              >
                {tok.slice(1, -1)}
              </span>
            ) : (
              <span key={i}>{tok}</span>
            ),
          )}
        </div>

        {/* Frosted privacy pill sitting gracefully above the emerald horizon */}
        <div
          style={{
            marginTop: 26,
            display: 'inline-flex',
            alignItems: 'center',
            gap: 12,
            padding: '14px 28px',
            borderRadius: 999,
            backgroundColor: 'rgba(255, 255, 255, 0.88)',
            border: '1.5px solid rgba(15, 23, 42, 0.08)',
            boxShadow: '0 10px 28px rgba(15, 23, 42, 0.08)',
            fontSize: locale === 'ru' ? 24 : 26,
            fontWeight: 500,
            color: '#1F2937',
            whiteSpace: 'nowrap',
            opacity: pillOp,
            transform: `translateY(${interpolate(pillOp, [0, 1], [14, 0])}px)`,
          }}
        >
          <span style={{color: '#159A67', display: 'inline-flex'}}>
            <Lock size={24} />
          </span>
          {copy[locale].privacy}
        </div>
      </div>
    </AbsoluteFill>
  );
};
