// Generates a warm, understated modern soundtrack and tactile UI SFX for Variant G (Editorial).
// Usage: node scripts/make-audio-editorial.mjs
// Writes:
//   public/music-editorial.wav
//   public/sfx-whoosh.wav
//   public/sfx-tick.wav
//   public/sfx-bubble.wav
//   public/sfx-sparkle.wav
import {mkdirSync, writeFileSync} from 'node:fs';

const RATE = 48000;

function writeWav(path, L, R = L) {
  const n = L.length;
  const buf = Buffer.alloc(44 + n * 4);
  buf.write('RIFF', 0);
  buf.writeUInt32LE(36 + n * 4, 4);
  buf.write('WAVEfmt ', 8);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(2, 22);
  buf.writeUInt32LE(RATE, 24);
  buf.writeUInt32LE(RATE * 4, 28);
  buf.writeUInt16LE(4, 32);
  buf.writeUInt16LE(16, 34);
  buf.write('data', 36);
  buf.writeUInt32LE(n * 4, 40);
  for (let i = 0; i < n; i++) {
    const l = Math.max(-1, Math.min(1, L[i]));
    const r = Math.max(-1, Math.min(1, R[i]));
    buf.writeInt16LE(Math.round(l * 32767), 44 + i * 4);
    buf.writeInt16LE(Math.round(r * 32767), 46 + i * 4);
  }
  mkdirSync('public', {recursive: true});
  writeFileSync(path, buf);
}

let seed = 4219;
const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
const midi = (m) => 440 * 2 ** ((m - 69) / 12);

// One-pole lowpass helper
function lowpass(x, cutoffHz) {
  const rc = 1 / (2 * Math.PI * cutoffHz);
  const dt = 1 / RATE;
  const a = dt / (rc + dt);
  const y = new Float32Array(x.length);
  let prev = 0;
  for (let i = 0; i < x.length; i++) {
    prev += a * (x[i] - prev);
    y[i] = prev;
  }
  return y;
}

// One-pole highpass helper
function highpass(x, cutoffHz) {
  const rc = 1 / (2 * Math.PI * cutoffHz);
  const dt = 1 / RATE;
  const a = rc / (rc + dt);
  const y = new Float32Array(x.length);
  let prevY = 0;
  let prevX = 0;
  for (let i = 0; i < x.length; i++) {
    prevY = a * (prevY + x[i] - prevX);
    prevX = x[i];
    y[i] = prevY;
  }
  return y;
}

function addStereo(L, R, startSec, data, gainL, gainR = gainL) {
  const s = Math.round(startSec * RATE);
  for (let i = 0; i < data.length && s + i < L.length; i++) {
    if (s + i >= 0) {
      L[s + i] += data[i] * gainL;
      R[s + i] += data[i] * gainR;
    }
  }
}

// Warm Rhodes / felt electric piano voice: soft tine FM transient decaying into a mellow warm body.
function rhodes(freq, dur, velocity = 1) {
  const len = Math.round(dur * RATE);
  const raw = new Float32Array(len);
  const w = 2 * Math.PI * freq;
  for (let i = 0; i < len; i++) {
    const t = i / RATE;
    const attack = Math.min(1, t / 0.008);
    const release = Math.min(1, (dur - t) / 0.18);
    const bodyEnv = attack * Math.exp(-t * 1.45) * Math.max(0, release);
    const tineEnv = Math.min(1, t / 0.003) * Math.exp(-t * 14);
    // Subtle bell-tine FM shimmer at attack
    const fm = 0.22 * velocity * tineEnv * Math.sin(w * 7 * t);
    const body = Math.sin(w * t + fm) + 0.24 * Math.sin(w * 2 * t) * Math.exp(-t * 2.5) + 0.06 * Math.sin(w * 3 * t) * Math.exp(-t * 5);
    raw[i] = body * bodyEnv * velocity;
  }
  return lowpass(raw, 2400);
}

// Airy warm synth pad: gentle detuned sines, deeply low-passed.
function warmPad(freqs, dur) {
  const len = Math.round(dur * RATE);
  const raw = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    const t = i / RATE;
    const env = Math.sin(Math.min(1, t / 0.75) * (Math.PI / 2)) * Math.sin(Math.min(1, Math.max(0, dur - t) / 0.85) * (Math.PI / 2));
    let v = 0;
    for (let k = 0; k < freqs.length; k++) {
      const f = freqs[k];
      v +=
        Math.sin(2 * Math.PI * f * t + k * 0.7) +
        0.5 * Math.sin(2 * Math.PI * f * 1.0025 * t + k * 1.3) +
        0.18 * Math.sin(2 * Math.PI * f * 2 * t);
    }
    raw[i] = (v / freqs.length) * env;
  }
  return lowpass(raw, 900);
}

// Round warm sub-bass
function subBass(freq, dur) {
  const len = Math.round(dur * RATE);
  const d = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    const t = i / RATE;
    const env = Math.min(1, t / 0.02) * Math.exp(-t * 0.85) * Math.min(1, Math.max(0, dur - t) / 0.12);
    d[i] = (Math.sin(2 * Math.PI * freq * t) + 0.18 * Math.sin(2 * Math.PI * freq * 2 * t)) * env;
  }
  return lowpass(d, 260);
}

// Soft deep muted kick (modern minimal electronic)
function softKick() {
  const dur = 0.28;
  const len = Math.round(dur * RATE);
  const d = new Float32Array(len);
  let ph = 0;
  for (let i = 0; i < len; i++) {
    const t = i / RATE;
    const f = 46 + 78 * Math.exp(-t * 36);
    ph += (2 * Math.PI * f) / RATE;
    const env = Math.min(1, t / 0.004) * Math.exp(-t * 11);
    d[i] = Math.sin(ph) * env;
  }
  return lowpass(d, 180);
}

// Organic soft finger snap / woody rim click
function softSnap() {
  const dur = 0.09;
  const len = Math.round(dur * RATE);
  const raw = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    const t = i / RATE;
    const n1 = (rnd() * 2 - 1) * Math.exp(-t * 55);
    const n2 = t > 0.009 ? (rnd() * 2 - 1) * Math.exp(-(t - 0.009) * 70) * 0.7 : 0;
    const wood = Math.sin(2 * Math.PI * 1180 * t) * Math.exp(-t * 90) * 0.35;
    raw[i] = n1 + n2 + wood;
  }
  return lowpass(highpass(raw, 1200), 4800);
}

// Silky brushed shaker
function softShaker(dur = 0.045) {
  const len = Math.round(dur * RATE);
  const raw = new Float32Array(len);
  for (let i = 0; i < len; i++) {
    const t = i / RATE;
    const env = Math.min(1, t / 0.005) * Math.exp(-t * 75);
    raw[i] = (rnd() * 2 - 1) * env;
  }
  return lowpass(highpass(raw, 6200), 12500);
}

// Smooth damped stereo reverb (darkened tail, no metallic ring)
function lushReverb(x, delaysMs, fb = 0.68, damp = 0.58) {
  const n = x.length;
  const y = new Float32Array(n);
  const preDelay = Math.round(0.018 * RATE);
  for (const dms of delaysMs) {
    const D = Math.round((dms / 1000) * RATE);
    const buf = new Float32Array(D);
    let idx = 0;
    let lp = 0;
    for (let i = 0; i < n; i++) {
      const src = i >= preDelay ? x[i - preDelay] : 0;
      const out = buf[idx];
      lp = out * (1 - damp) + lp * damp;
      buf[idx] = src + lp * fb;
      idx = (idx + 1) % D;
      y[i] += out / delaysMs.length;
    }
  }
  return lowpass(y, 3200);
}

// 1. Build main editorial soundtrack (28 s, 105 bpm)
function buildMusic() {
  const seconds = 28;
  const n = Math.round(seconds * RATE);
  const L = new Float32Array(n);
  const R = new Float32Array(n);
  const dryL = new Float32Array(n);
  const dryR = new Float32Array(n);

  const bpm = 105;
  const beat = 60 / bpm;
  const bar = beat * 4;

  // Uplifting, calm Apple-product harmony: Fmaj9 → G6/9 → Em9 → Am9
  const chords = [
    {bass: 41, notes: [53, 57, 60, 64, 67]}, // Fmaj9
    {bass: 43, notes: [55, 59, 62, 64, 69]}, // G6/9
    {bass: 40, notes: [52, 55, 59, 62, 66]}, // Em9
    {bass: 45, notes: [52, 57, 60, 64, 67]}, // Am9
  ];

  const totalBars = Math.ceil(seconds / bar);
  const fadeOutBarAt = seconds - 3.6;

  for (let b = 0; b < totalBars; b++) {
    const t0 = b * bar;
    if (t0 > seconds - 1.5) break;
    const ch = chords[b % chords.length];
    const isEnding = t0 >= fadeOutBarAt;

    // Warm pad underneath
    const p = warmPad(
      ch.notes.slice(0, 4).map((m) => midi(m)),
      isEnding ? Math.max(1.5, seconds - t0 - 0.3) : bar + 0.35,
    );
    addStereo(L, R, t0, p, 0.065, 0.065);

    // Warm sub-bass
    const bassDur = isEnding ? Math.max(1.2, seconds - t0 - 0.5) : bar * 0.92;
    const bs = subBass(midi(ch.bass), bassDur);
    addStereo(dryL, dryR, t0, bs, 0.24, 0.24);

    // Gentle rolled Rhodes chord on beat 1
    ch.notes.forEach((m, idx) => {
      const note = rhodes(midi(m), isEnding ? 2.8 : bar * 0.85, isEnding ? 0.65 : 0.78);
      const pan = 0.25 + (idx / Math.max(1, ch.notes.length - 1)) * 0.5;
      addStereo(L, R, t0 + idx * 0.024, note, 0.085 * (1 - pan) * 1.6, 0.085 * pan * 1.6);
    });

    if (isEnding) {
      // Soft high bell sparkle on the ending chord
      const high = rhodes(midi(ch.notes[ch.notes.length - 1] + 12), 2.4, 0.5);
      addStereo(L, R, t0 + beat * 0.5, high, 0.04, 0.06);
      break;
    }

    // Subtle, tasteful melodic breath (only 2-3 spaced notes per bar, NOT busy arpeggios!)
    const motif = b % 2 === 0 ? [
      {at: beat * 1.5, note: ch.notes[4] + 12, vel: 0.42},
      {at: beat * 2.5, note: ch.notes[3] + 12, vel: 0.34},
      {at: beat * 3.5, note: ch.notes[2] + 12, vel: 0.38},
    ] : [
      {at: beat * 1.5, note: ch.notes[3] + 12, vel: 0.40},
      {at: beat * 3.0, note: ch.notes[4] + 12, vel: 0.36},
    ];
    for (const ev of motif) {
      const pl = rhodes(midi(ev.note), 1.35, ev.vel);
      addStereo(L, R, t0 + ev.at, pl, 0.052, 0.068);
    }

    // Minimal groove enters gracefully from bar 1 (beat 2.5s+)
    if (b >= 1) {
      const kickHits = [0, beat * 2.5];
      for (const kh of kickHits) {
        const k = softKick();
        addStereo(dryL, dryR, t0 + kh, k, 0.17, 0.17);
      }
      // Subtle finger snap on 2 and 4
      for (const sh of [beat * 1, beat * 3]) {
        const sn = softSnap();
        addStereo(L, R, t0 + sh, sn, 0.048, 0.056);
      }
      // Silky 8th-note brushed shaker
      for (let e = 0; e < 8; e++) {
        const shk = softShaker(e % 2 ? 0.055 : 0.035);
        const g = e % 2 ? 0.022 : 0.011;
        const swing = e % 2 ? 0.012 : 0;
        addStereo(dryL, dryR, t0 + e * (beat / 2) + swing, shk, g * 0.85, g * 1.15);
      }
    }
  }

  const wetL = lushReverb(L, [31.1, 41.7, 53.3, 67.1]);
  const wetR = lushReverb(R, [33.7, 43.9, 57.1, 71.3]);

  const outL = new Float32Array(n);
  const outR = new Float32Array(n);
  let peak = 0;
  for (let i = 0; i < n; i++) {
    const t = i / RATE;
    const fade = Math.min(1, t / 0.12) * Math.min(1, Math.max(0, seconds - t) / 1.4);
    let l = (dryL[i] + L[i] * 0.78 + wetL[i] * 0.42) * fade;
    let r = (dryR[i] + R[i] * 0.78 + wetR[i] * 0.42) * fade;
    // Gentle analog soft-clip warmth
    l = Math.tanh(l * 1.15) / 1.15;
    r = Math.tanh(r * 1.15) / 1.15;
    outL[i] = l;
    outR[i] = r;
    peak = Math.max(peak, Math.abs(l), Math.abs(r));
  }
  const gain = 0.72 / (peak || 1);
  for (let i = 0; i < n; i++) {
    outL[i] *= gain;
    outR[i] *= gain;
  }
  writeWav('public/music-editorial.wav', outL, outR);
}

// 2. Silky bandpass-swept air whoosh (0.30s)
function buildWhoosh() {
  const dur = 0.30;
  const n = Math.round(dur * RATE);
  const L = new Float32Array(n);
  const R = new Float32Array(n);
  // Pink-ish noise via simple 3-stage filter
  let b0 = 0, b1 = 0, b2 = 0;
  // State-variable bandpass with sweeping cutoff
  let lowL = 0, bandL = 0, lowR = 0, bandR = 0;
  for (let i = 0; i < n; i++) {
    const u = i / n;
    const white = rnd() * 2 - 1;
    b0 = 0.997 * b0 + white * 0.029;
    b1 = 0.985 * b1 + white * 0.032;
    b2 = 0.950 * b2 + white * 0.048;
    const pink = b0 + b1 + b2 + white * 0.018;
    const env = Math.sin(u * Math.PI) ** 1.6;
    const fc = 280 + 1350 * Math.sin(u * Math.PI);
    const f = 2 * Math.sin((Math.PI * fc) / RATE);
    const q = 0.55;
    lowL += f * bandL;
    const highL = pink - lowL - q * bandL;
    bandL += f * highL;

    const white2 = rnd() * 2 - 1;
    const pink2 = pink * 0.7 + white2 * 0.04;
    lowR += f * bandR;
    const highR = pink2 - lowR - q * bandR;
    bandR += f * highR;

    L[i] = bandL * env * 1.4;
    R[i] = bandR * env * 1.4;
  }
  let peak = 0;
  for (let i = 0; i < n; i++) peak = Math.max(peak, Math.abs(L[i]), Math.abs(R[i]));
  const g = 0.45 / (peak || 1);
  for (let i = 0; i < n; i++) {
    L[i] *= g;
    R[i] *= g;
  }
  writeWav('public/sfx-whoosh.wav', L, R);
}

// 3. Crisp Apple-style minimal tactile tick (0.045s)
function buildTick() {
  const dur = 0.045;
  const n = Math.round(dur * RATE);
  const d = new Float32Array(n);
  for (let i = 0; i < n; i++) {
    const t = i / RATE;
    const env = Math.min(1, t / 0.001) * Math.exp(-t * 170);
    const tone = Math.sin(2 * Math.PI * 1950 * t) * 0.6 + Math.sin(2 * Math.PI * 3400 * t) * 0.3 + (rnd() * 2 - 1) * 0.25 * Math.exp(-t * 240);
    d[i] = tone * env;
  }
  const filtered = lowpass(highpass(d, 700), 5500);
  let peak = 0;
  for (const v of filtered) peak = Math.max(peak, Math.abs(v));
  const g = 0.42 / (peak || 1);
  writeWav('public/sfx-tick.wav', filtered.map((v) => v * g));
}

// 4. Clean joyful upward bubble pop (0.14s) for AI icon & price suggestion
function buildBubble() {
  const dur = 0.14;
  const n = Math.round(dur * RATE);
  const d = new Float32Array(n);
  let ph = 0;
  for (let i = 0; i < n; i++) {
    const t = i / RATE;
    const f = 410 + 540 * (1 - Math.exp(-t * 28));
    ph += (2 * Math.PI * f) / RATE;
    const env = Math.min(1, t / 0.004) * Math.exp(-t * 26);
    d[i] = (Math.sin(ph) + 0.16 * Math.sin(ph * 2) * Math.exp(-t * 35)) * env;
  }
  let peak = 0;
  for (const v of d) peak = Math.max(peak, Math.abs(v));
  const g = 0.5 / (peak || 1);
  writeWav('public/sfx-bubble.wav', d.map((v) => v * g));
}

// 5. Lush airy 3-note crystal chime (0.95s) for "Even" / closing payoff
function buildSparkle() {
  const dur = 0.95;
  const n = Math.round(dur * RATE);
  const L = new Float32Array(n);
  const R = new Float32Array(n);
  const notes = [
    {f: 987.77, at: 0.0, pan: 0.35, amp: 0.85},   // B5
    {f: 1318.51, at: 0.06, pan: 0.65, amp: 0.95}, // E6
    {f: 1479.98, at: 0.125, pan: 0.45, amp: 0.78}, // F#6
  ];
  for (const nt of notes) {
    const s0 = Math.round(nt.at * RATE);
    for (let i = s0; i < n; i++) {
      const t = (i - s0) / RATE;
      const env = Math.min(1, t / 0.006) * Math.exp(-t * 4.8);
      const sig =
        (Math.sin(2 * Math.PI * nt.f * t) +
          0.22 * Math.sin(2 * Math.PI * nt.f * 2.002 * t) * Math.exp(-t * 9) +
          0.08 * Math.sin(2 * Math.PI * nt.f * 3 * t) * Math.exp(-t * 14)) *
        env *
        nt.amp;
      L[i] += sig * (1 - nt.pan) * 1.4;
      R[i] += sig * nt.pan * 1.4;
    }
  }
  let peak = 0;
  for (let i = 0; i < n; i++) peak = Math.max(peak, Math.abs(L[i]), Math.abs(R[i]));
  const g = 0.42 / (peak || 1);
  for (let i = 0; i < n; i++) {
    L[i] *= g;
    R[i] *= g;
  }
  writeWav('public/sfx-sparkle.wav', L, R);
}

buildMusic();
buildWhoosh();
buildTick();
buildBubble();
buildSparkle();
console.log('wrote public/music-editorial.wav and public/sfx-{whoosh,tick,bubble,sparkle}.wav');
