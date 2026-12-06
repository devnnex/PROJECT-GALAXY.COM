import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import MeetingAudioLayer from './MeetingAudioLayer';
import { claimMeetingAudioSession, meetingTransportStream } from '../services/meeting-audio-continuity';
import { setPwaMeetingState } from '../services/pwa-updates';
import { ArrowRight, Camera, CameraOff, Check, Clock3, Copy, Eraser, Hand, ListMusic, Lock, LogIn, MessageCircle, Mic, MicOff, MonitorUp, MousePointer2, Music2, Pause, Pencil, PhoneOff, PictureInPicture2, Play, Plus, Reply, RotateCcw, Send, ShieldCheck, SkipBack, SkipForward, SmilePlus, Trash2, Unlock, UploadCloud, UserPlus, Users, Video, Volume2, VolumeX, X } from 'lucide-react';
import { api } from '../services/api';
import { getMeetingAccess, SupabaseMeetingConnection } from '../services/meetingClient';
import { onOnlineUsersChange, primeRealtime, releaseRealtimePrime } from '../services/supabase';
import { MEETING_MUSIC_TRACKS } from '../data/meetingMusic';
import { getMeetingMusicPlaybackPlan, isMeetingMusicStateContinuous } from '../meeting-music-playback';
import { membershipForAvatar } from '../membership-badges';
import ConstellationAvatar from './ConstellationAvatar';

const EMOJIS = ['👍', '👏', '❤️', '😂', '🎉', '🔥'];
const MESSAGE_EMOJIS = [...EMOJIS, '😊', '🙏', '🤔', '✅', '🚀', '💡'];
const MONEY_ROCKET_REACTION = 'MONEY_ROCKET';
const MONEY_ROCKET_ASSET = `${import.meta.env.BASE_URL}assets/money-rocket-reaction.png`;
const MONEY_CHARACTER_ASSET = `${import.meta.env.BASE_URL}assets/money-character-reaction.png`;
const MONEY_ALIEN_ASSET = `${import.meta.env.BASE_URL}assets/money-alien-reaction.png`;
const GALACTIC_TAKE_PROFIT_REACTION = 'GALACTIC_TAKE_PROFIT';
const GALACTIC_ARMOR_STAGE_ONE = `${import.meta.env.BASE_URL}assets/ironman-stage-1-transparent.png`;
const GALACTIC_ARMOR_BLUEPRINT = `${import.meta.env.BASE_URL}assets/ironman-blueprint-transition.png`;
const GALACTIC_ARMOR_ACTION = `${import.meta.env.BASE_URL}assets/ironman-action-transition.png`;
const GALACTIC_ARMOR_FINAL = `${import.meta.env.BASE_URL}assets/ironman-logo-transparent.png`;
const PHOENIX_TRANSFORM_REACTION = 'PHOENIX_TRANSFORM';
const PHOENIX_BASE_ASSET = `${import.meta.env.BASE_URL}assets/phoenix-base-reaction.png`;
const PHOENIX_SUPER_ASSET = `${import.meta.env.BASE_URL}assets/phoenix-super-reaction.png`;
const PHOENIX_LIGHTNING_ASSET = `${import.meta.env.BASE_URL}assets/phoenix-lightning.webm`;
const MCLAREN_PROFIT_ASSET = `${import.meta.env.BASE_URL}assets/mclaren-profit-reaction.png`;
const GALAXY_DANCER_ASSET = `${import.meta.env.BASE_URL}assets/galaxy-dancer-reaction.webp`;
const GALAXY_DANCER_ICON = `${import.meta.env.BASE_URL}assets/galaxy-dancer-reaction-icon.png`;
const GALAXY_DANCER_SOUND = `${import.meta.env.BASE_URL}assets/galaxy-dancer-reaction.mp3`;
const MEETING_MUSIC_CONTROLLER_EMAIL = 'elkin56ty@gmail.com';
const COSMIC_REACTIONS = [
  { id: MONEY_ROCKET_REACTION, label: 'Cohete de dinero', asset: MONEY_ROCKET_ASSET },
  { id: 'MONEY_CHARACTER', label: 'Personaje millonario', asset: MONEY_CHARACTER_ASSET },
  { id: 'MONEY_ALIEN', label: 'Portal alien de dinero', asset: MONEY_ALIEN_ASSET },
  { id: GALACTIC_TAKE_PROFIT_REACTION, label: 'Take Profit Galáctico', asset: GALACTIC_ARMOR_STAGE_ONE },
  { id: PHOENIX_TRANSFORM_REACTION, label: 'Transformación del fénix', asset: PHOENIX_BASE_ASSET },
  { id: 'UFO', label: 'McLaren Profit', asset: MCLAREN_PROFIT_ASSET, launcherClass: 'mclaren-profit-launcher' },
  { id: 'ALIEN', label: 'Enviar alien', icon: '👽' },
  { id: 'ALIEN_BIRTHDAY', label: 'Muñeco bailarín', asset: GALAXY_DANCER_ICON, launcherClass: 'galaxy-dancer-launcher' },
];

function PhoenixTransformReaction({ senderName, silent = false }) {
  const videoRef = useRef(null);
  useEffect(() => {
    const video = videoRef.current; if (!video) return undefined;
    video.muted = silent; video.volume = .72; video.currentTime = 0;
    const play = () => video.play().catch(() => {});
    play(); window.addEventListener('galaxy:resume-meeting-audio', play); window.addEventListener('pointerdown', play, true);
    return () => { window.removeEventListener('galaxy:resume-meeting-audio', play); window.removeEventListener('pointerdown', play, true); video.pause(); };
  }, [silent]);
  return <span className="phoenix-transform-reaction" role="img" aria-label="Fénix transformándose con un estallido y rayos"><video ref={videoRef} src={PHOENIX_LIGHTNING_ASSET} autoPlay playsInline muted={silent} preload="auto" controls={false} disablePictureInPicture /><img className="phoenix-base-form" src={PHOENIX_BASE_ASSET} alt="" /><i aria-hidden="true" /><b aria-hidden="true" /><img className="phoenix-super-form" src={PHOENIX_SUPER_ASSET} alt="" /><small className="reaction-sender">{senderName}</small></span>;
}

function GalaxyDancerReaction({ senderName, silent = false }) {
  const audioRef = useRef(null);
  useEffect(() => {
    const audio = audioRef.current; if (!audio) return undefined;
    audio.muted = silent; audio.volume = .78; audio.currentTime = 0;
    const play = () => audio.play().catch(() => {});
    play(); window.addEventListener('galaxy:resume-meeting-audio', play); window.addEventListener('pointerdown', play, true);
    return () => { window.removeEventListener('galaxy:resume-meeting-audio', play); window.removeEventListener('pointerdown', play, true); audio.pause(); audio.currentTime = 0; };
  }, [silent]);
  return <span className="galaxy-dancer-reaction" role="img" aria-label="Muñeco bailando"><picture><source srcSet={GALAXY_DANCER_ASSET} type="image/webp" /><img className="galaxy-dancer-visual" src={GALAXY_DANCER_ICON} alt="" /></picture><audio ref={audioRef} src={GALAXY_DANCER_SOUND} autoPlay muted={silent} preload="auto" /> <small className="reaction-sender">{senderName}</small></span>;
}

function GalacticTakeProfitReaction({ senderName }) {
  return <span className="galactic-take-profit-reaction" role="img" aria-label="Secuencia de armadura cósmica culminando en un Take Profit Galáctico">
    <img className="galactic-armor-stage galactic-armor-stage-one" src={GALACTIC_ARMOR_STAGE_ONE} alt="" />
    <span className="galactic-thruster-rig" aria-hidden="true"><i className="galactic-thruster galactic-thruster-left-hand" /><i className="galactic-thruster galactic-thruster-right-hand" /><i className="galactic-thruster galactic-thruster-left-foot" /><i className="galactic-thruster galactic-thruster-right-foot" /></span>
    <i className="galactic-armor-transition galactic-armor-transition-blueprint" aria-hidden="true" />
    <img className="galactic-armor-stage galactic-armor-stage-blueprint" src={GALACTIC_ARMOR_BLUEPRINT} alt="" />
    <i className="galactic-armor-transition galactic-armor-transition-action" aria-hidden="true" />
    <img className="galactic-armor-stage galactic-armor-stage-action" src={GALACTIC_ARMOR_ACTION} alt="" />
    <i className="galactic-armor-transition galactic-armor-transition-launch" aria-hidden="true" />
    <img className="galactic-armor-stage galactic-armor-stage-final" src={GALACTIC_ARMOR_FINAL} alt="" />
    <span className="galactic-profit-burst" aria-hidden="true">
      <strong>TAKE PROFIT<br />GALÁCTICO</strong><em>ORO + USDT</em>
      <span className="galactic-profit-rain">
        <b>$</b><b>USDT</b><b>$</b><b>USDT</b><b>$</b><b>USDT</b>
        <i /><i /><i /><i /><i />
      </span>
    </span>
    <small className="reaction-sender">{senderName}</small>
  </span>;
}

function isDesktopMeetingDevice() {
  if (typeof navigator === 'undefined') return false;
  if (typeof navigator.userAgentData?.mobile === 'boolean') return !navigator.userAgentData.mobile;
  const agent = navigator.userAgent || '';
  if (/Macintosh/i.test(agent) && navigator.maxTouchPoints > 1) return false;
  return !/Android|iPhone|iPad|iPod|Mobile/i.test(agent);
}

function voiceCaptureConstraints() {
  const desktop = isDesktopMeetingDevice();
  return {
    echoCancellation: { ideal: true },
    noiseSuppression: { ideal: true },
    voiceIsolation: { ideal: true },
    autoGainControl: { ideal: !desktop },
    channelCount: { ideal: 1 },
    sampleRate: { ideal: 48000 },
    sampleSize: { ideal: 16 },
    latency: { ideal: 0.04 },
  };
}

let sharedMeetingAudioContext = null;
let sharedMeetingOutputBus = null;
let sharedMeetingAudioKeepAlive = null;
let sharedMeetingMediaKeepAlive = null;
const meetingReactionAudioBuffers = new Map();
const meetingReactionPlaybacks = new Map();

function meetingAudioContext() {
  const Context = globalThis.AudioContext || globalThis.webkitAudioContext;
  if (!Context) return null;
  if (!sharedMeetingAudioContext || sharedMeetingAudioContext.state === 'closed') sharedMeetingAudioContext = new Context();
  return sharedMeetingAudioContext;
}

function meetingOutputBus() {
  const context = meetingAudioContext(); if (!context) return null;
  if (sharedMeetingOutputBus?.context === context) return sharedMeetingOutputBus;
  const input = context.createGain();
  const compressor = context.createDynamicsCompressor(); compressor.threshold.value = -10; compressor.knee.value = 8; compressor.ratio.value = 6; compressor.attack.value = .006; compressor.release.value = .16;
  const limiter = context.createDynamicsCompressor(); limiter.threshold.value = -1; limiter.knee.value = 0; limiter.ratio.value = 20; limiter.attack.value = .001; limiter.release.value = .08;
  input.connect(compressor).connect(limiter).connect(context.destination);
  sharedMeetingOutputBus = { context, input };
  return sharedMeetingOutputBus;
}

function keepMeetingAudioAlive() {
  keepMeetingMediaAlive();
  const context = meetingAudioContext(); if (!context) return null;
  if (context.state === 'suspended' || context.state === 'interrupted') context.resume?.().catch(() => {});
  if (sharedMeetingAudioKeepAlive?.context === context) return context;
  sharedMeetingAudioKeepAlive?.source?.stop?.();
  const source = context.createConstantSource(); const gain = context.createGain(); source.offset.value = 1; gain.gain.value = .000001;
  source.connect(gain).connect(context.destination); source.start(); sharedMeetingAudioKeepAlive = { context, source, gain };
  return context;
}

function keepMeetingMediaAlive() {
  if (!sharedMeetingMediaKeepAlive) {
    const sampleRate = 8000; const samples = sampleRate; const buffer = new ArrayBuffer(44 + samples * 2); const view = new DataView(buffer);
    const text = (offset, value) => { for (let index = 0; index < value.length; index += 1) view.setUint8(offset + index, value.charCodeAt(index)); };
    text(0, 'RIFF'); view.setUint32(4, 36 + samples * 2, true); text(8, 'WAVE'); text(12, 'fmt '); view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 1, true); view.setUint32(24, sampleRate, true); view.setUint32(28, sampleRate * 2, true); view.setUint16(32, 2, true); view.setUint16(34, 16, true); text(36, 'data'); view.setUint32(40, samples * 2, true);
    for (let index = 0; index < samples; index += 1) view.setInt16(44 + index * 2, index % 2 ? 1 : -1, true);
    const url = URL.createObjectURL(new Blob([buffer], { type: 'audio/wav' })); const audio = new Audio(url);
    audio.loop = true; audio.preload = 'auto'; audio.volume = .01; audio.playsInline = true; audio.setAttribute('playsinline', '');
    sharedMeetingMediaKeepAlive = { audio, url };
  }
  sharedMeetingMediaKeepAlive.audio.play().catch(() => {});
}

function stopMeetingAudioKeepAlive() {
  if (sharedMeetingAudioKeepAlive) {
    try { sharedMeetingAudioKeepAlive.source.stop(); } catch {}
    sharedMeetingAudioKeepAlive.source.disconnect(); sharedMeetingAudioKeepAlive.gain.disconnect(); sharedMeetingAudioKeepAlive = null;
  }
  if (sharedMeetingMediaKeepAlive) { sharedMeetingMediaKeepAlive.audio.pause(); URL.revokeObjectURL(sharedMeetingMediaKeepAlive.url); sharedMeetingMediaKeepAlive = null; }
}

async function meetingReactionBuffer(source) {
  const context = meetingAudioContext(); if (!context || !source) return null;
  if (!meetingReactionAudioBuffers.has(source)) {
    meetingReactionAudioBuffers.set(source, fetch(source).then((response) => {
      if (!response.ok) throw new Error('No fue posible cargar el sonido de la animación.');
      return response.arrayBuffer();
    }).then((buffer) => context.decodeAudioData(buffer)).catch(() => null));
  }
  return meetingReactionAudioBuffers.get(source);
}

function stopMeetingReactionSound(reactionId) {
  const playback = meetingReactionPlaybacks.get(reactionId);
  if (!playback) return;
  playback.cancelled = true; playback.stop?.(); meetingReactionPlaybacks.delete(reactionId);
}

function stopAllMeetingReactionSounds() {
  [...meetingReactionPlaybacks.keys()].forEach(stopMeetingReactionSound);
}

async function playMeetingReactionSound(emoji, reactionId) {
  const source = emoji === PHOENIX_TRANSFORM_REACTION ? PHOENIX_LIGHTNING_ASSET : emoji === 'ALIEN_BIRTHDAY' ? GALAXY_DANCER_SOUND : '';
  if (!source) return true;
  const playback = { cancelled: false, stop: null }; meetingReactionPlaybacks.set(reactionId, playback);
  const output = meetingOutputBus(); const context = output?.context; if (!context) return false;
  if (context.state === 'suspended') await context.resume().catch(() => {});
  const buffer = await meetingReactionBuffer(source); if (!buffer || context.state !== 'running') return false;
  if (playback.cancelled) return true;
  const player = context.createBufferSource(); const gain = context.createGain(); gain.gain.value = 3;
  const limiter = context.createDynamicsCompressor(); limiter.threshold.value = -1; limiter.knee.value = 0; limiter.ratio.value = 20; limiter.attack.value = .001; limiter.release.value = .12;
  player.buffer = buffer; player.connect(gain).connect(limiter).connect(output.input); player.start();
  let stopped = false;
  playback.stop = () => { if (stopped) return; stopped = true; try { player.stop(); } catch {} player.disconnect(); gain.disconnect(); limiter.disconnect(); if (meetingReactionPlaybacks.get(reactionId) === playback) meetingReactionPlaybacks.delete(reactionId); };
  player.addEventListener('ended', playback.stop, { once: true });
  return true;
}

const longRangeMicrophoneCleanup = new WeakMap();
const longRangeMicrophoneSources = new WeakMap();

function reliableMeetingStream(stream, hidden = document.hidden) {
  return meetingTransportStream(stream, { nativeTrack: longRangeMicrophoneSources.get(stream?.getAudioTracks()[0]), hidden, contextState: sharedMeetingAudioContext?.state });
}

function setMeetingTrackEnabled(track, enabled) {
  if (!track) return;
  track.enabled = enabled;
  const nativeTrack = longRangeMicrophoneSources.get(track);
  if (nativeTrack) nativeTrack.enabled = enabled;
}

function stopMeetingTrack(track) {
  const cleanup = longRangeMicrophoneCleanup.get(track);
  if (cleanup) cleanup(); else track?.stop();
}

function stopMeetingStream(stream) {
  stream?.getTracks().forEach(stopMeetingTrack);
}

async function createLongRangeMicrophoneStream(capturedStream) {
  const rawTrack = capturedStream?.getAudioTracks()[0]; const context = meetingAudioContext();
  if (!rawTrack || !context) return capturedStream;
  const desktop = isDesktopMeetingDevice();
  try { rawTrack.contentHint = 'speech'; } catch {}
  try {
    if (context.state === 'suspended') await context.resume();
    if (context.state !== 'running') return capturedStream;
    const source = context.createMediaStreamSource(new MediaStream([rawTrack]));
    const highPass = context.createBiquadFilter(); highPass.type = 'highpass'; highPass.frequency.value = desktop ? 110 : 85; highPass.Q.value = .7;
    const noiseFloor = context.createBiquadFilter(); noiseFloor.type = 'lowpass'; noiseFloor.frequency.value = desktop ? 6500 : 8000; noiseFloor.Q.value = .7;
    const warmth = context.createBiquadFilter(); warmth.type = 'lowshelf'; warmth.frequency.value = 180; warmth.gain.value = desktop ? 1 : 1.5;
    const clarity = context.createBiquadFilter(); clarity.type = 'peaking'; clarity.frequency.value = 2600; clarity.Q.value = .8; clarity.gain.value = desktop ? 1.5 : 2;
    const deEsser = context.createBiquadFilter(); deEsser.type = 'highshelf'; deEsser.frequency.value = desktop ? 4200 : 5200; deEsser.gain.value = desktop ? -7 : -4.5;
    const boost = context.createGain(); boost.gain.value = desktop ? 3 : 3.5;
    const compressor = context.createDynamicsCompressor(); compressor.threshold.value = desktop ? -28 : -24; compressor.knee.value = desktop ? 14 : 18; compressor.ratio.value = desktop ? 3.5 : 4; compressor.attack.value = desktop ? .012 : .008; compressor.release.value = desktop ? .18 : .25;
    const outputGain = context.createGain(); outputGain.gain.value = desktop ? 1.9 : 1.7;
    const limiter = context.createDynamicsCompressor(); limiter.threshold.value = -2.5; limiter.knee.value = 0; limiter.ratio.value = 20; limiter.attack.value = .002; limiter.release.value = .08;
    const destination = context.createMediaStreamDestination();
    source.connect(highPass).connect(noiseFloor).connect(warmth).connect(clarity).connect(deEsser).connect(boost).connect(compressor).connect(outputGain).connect(limiter).connect(destination);
    const processedTrack = destination.stream.getAudioTracks()[0];
    if (!processedTrack) { source.disconnect(); highPass.disconnect(); noiseFloor.disconnect(); warmth.disconnect(); clarity.disconnect(); deEsser.disconnect(); boost.disconnect(); compressor.disconnect(); outputGain.disconnect(); limiter.disconnect(); return capturedStream; }
    try { processedTrack.contentHint = 'speech'; } catch {}
    let closed = false;
    const close = () => {
      if (closed) return; closed = true; longRangeMicrophoneCleanup.delete(processedTrack); longRangeMicrophoneSources.delete(processedTrack); rawTrack.removeEventListener('ended', close);
      source.disconnect(); highPass.disconnect(); noiseFloor.disconnect(); warmth.disconnect(); clarity.disconnect(); deEsser.disconnect(); boost.disconnect(); compressor.disconnect(); outputGain.disconnect(); limiter.disconnect(); destination.disconnect?.(); rawTrack.stop(); processedTrack.stop();
    };
    rawTrack.addEventListener('ended', close, { once: true }); longRangeMicrophoneCleanup.set(processedTrack, close); longRangeMicrophoneSources.set(processedTrack, rawTrack);
    return new MediaStream([processedTrack, ...capturedStream.getVideoTracks()]);
  } catch { return capturedStream; }
}

function primeMeetingAudio() {
  const context = keepMeetingAudioAlive();
  keepMeetingMediaAlive();
  if (context?.state === 'suspended') context.resume().catch(() => {});
  meetingReactionBuffer(PHOENIX_LIGHTNING_ASSET); meetingReactionBuffer(GALAXY_DANCER_SOUND);
  window.dispatchEvent(new Event('galaxy:resume-meeting-audio'));
}

function CosmicReaction({ reaction, senderName, soundManaged = false }) {
  const sender = <small className="reaction-sender">{senderName || 'Participante'}</small>;
  if (reaction === MONEY_ROCKET_REACTION) return <span className="money-rocket-reaction"><img src={MONEY_ROCKET_ASSET} alt="" />{sender}</span>;
  if (reaction === 'MONEY_CHARACTER') return <span className="money-character-reaction" role="img" aria-label="Personaje rodeado de dinero"><img src={MONEY_CHARACTER_ASSET} alt="" />{sender}</span>;
  if (reaction === 'MONEY_ALIEN') return <span className="money-alien-reaction" role="img" aria-label="Alien en un portal de dinero"><img src={MONEY_ALIEN_ASSET} alt="" />{sender}</span>;
  if (reaction === GALACTIC_TAKE_PROFIT_REACTION) return <GalacticTakeProfitReaction senderName={senderName || 'Participante'} />;
  if (reaction === PHOENIX_TRANSFORM_REACTION) return <PhoenixTransformReaction senderName={senderName || 'Participante'} silent={soundManaged} />;
  if (reaction === 'UFO') return <span className="mclaren-profit-reaction" role="img" aria-label="McLaren acelerando con fuego, lluvia de billetes y meteorito Profit"><span className="mclaren-profit-machine"><img className="mclaren-profit-car" src={MCLAREN_PROFIT_ASSET} alt="" /><span className="mclaren-profit-exhaust" aria-hidden="true"><i /><i /><b /></span></span><span className="mclaren-profit-bills" aria-hidden="true">{Array.from({ length: 32 }, (_, index) => <i key={index} style={{ '--bill-left': `${4 + ((index * 37) % 92)}%`, '--bill-peak': `${6 + ((index * 23) % 29)}%`, '--bill-rotate': `${((index * 47) % 180) - 90}deg`, '--bill-delay': `${2.05 + (index % 8) * .1}s`, '--bill-duration': `${3.72 + (index % 5) * .2}s` }} />)}</span><span className="mclaren-profit-meteor" aria-hidden="true"><i /><b /></span><span className="mclaren-profit-firework" aria-hidden="true"><i /><b /><strong>PROFIT</strong></span>{sender}</span>;
  if (reaction === 'ALIEN') return <span className="alien-reaction" role="img" aria-label="Alien"><i>👽</i><b>¡Saludos, terrícola!</b>{sender}</span>;
  if (reaction === 'ALIEN_BIRTHDAY') return <GalaxyDancerReaction senderName={senderName || 'Participante'} silent={soundManaged} />;
  return <span><i className="reaction-symbol">{reaction}</i>{sender}</span>;
}

function createMeetingPipPlaceholder(title) {
  const canvas = document.createElement('canvas'); canvas.width = 640; canvas.height = 360;
  const context = canvas.getContext('2d');
  if (!context || typeof canvas.captureStream !== 'function') return null;
  const stars = Array.from({ length: 36 }, (_, index) => ({ x: (index * 97) % canvas.width, y: (index * 53) % canvas.height, r: 1 + index % 3 }));
  const draw = () => {
    const glow = context.createRadialGradient(320, 155, 18, 320, 155, 300);
    glow.addColorStop(0, '#3a2162'); glow.addColorStop(.48, '#171021'); glow.addColorStop(1, '#070509');
    context.fillStyle = glow; context.fillRect(0, 0, canvas.width, canvas.height);
    context.fillStyle = 'rgba(210,190,255,.72)'; stars.forEach((star) => { context.beginPath(); context.arc(star.x, star.y, star.r, 0, Math.PI * 2); context.fill(); });
    context.beginPath(); context.arc(320, 145, 58, 0, Math.PI * 2); context.strokeStyle = '#9b70ed'; context.lineWidth = 2; context.shadowBlur = 28; context.shadowColor = '#8b58e0'; context.stroke(); context.shadowBlur = 0;
    context.fillStyle = '#eee6fa'; context.textAlign = 'center'; context.font = '600 25px Manrope, sans-serif'; context.fillText(String(title || 'Reunión activa').slice(0, 38), 320, 250);
    context.fillStyle = '#72d69f'; context.font = '600 15px DM Sans, sans-serif'; context.fillText('●  Audio conectado', 320, 282);
  };
  draw(); const timer = setInterval(draw, 1000); const stream = canvas.captureStream(4);
  return { stream, close() { clearInterval(timer); stream.getTracks().forEach((track) => track.stop()); } };
}

function announceRaisedHand(name) {
  const synthesis = globalThis.speechSynthesis; const Utterance = globalThis.SpeechSynthesisUtterance;
  if (!synthesis || typeof Utterance !== 'function') return;
  const participantName = String(name || 'Un participante').replace(/\s+/g, ' ').trim().slice(0, 100) || 'Un participante';
  const announcement = new Utterance(`${participantName} tiene una pregunta.`);
  announcement.lang = 'es-CO'; announcement.rate = .96; announcement.pitch = 1; announcement.volume = .9;
  const spanishVoice = synthesis.getVoices?.().find((voice) => /^es(?:-|_)/i.test(voice.lang));
  if (spanishVoice) announcement.voice = spanishVoice;
  synthesis.speak(announcement);
}

function AudioMeter({ stream, enabled = true, onSpeakingChange, label = 'Nivel de voz' }) {
  const [level, setLevel] = useState(0); const speakingRef = useRef(false);
  useEffect(() => {
    if (!stream || !enabled || !stream.getAudioTracks().length) { setLevel(0); if (speakingRef.current) onSpeakingChange?.(false); speakingRef.current = false; return undefined; }
    const context = meetingAudioContext(); if (!context) return undefined;
    const analyser = context.createAnalyser(); analyser.fftSize = 256; analyser.smoothingTimeConstant = .72;
    const source = context.createMediaStreamSource(new MediaStream(stream.getAudioTracks())); source.connect(analyser);
    const samples = new Uint8Array(analyser.fftSize); let frame = 0;
    const read = () => {
      analyser.getByteTimeDomainData(samples); let sum = 0;
      for (const value of samples) { const normalized = (value - 128) / 128; sum += normalized * normalized; }
      const rms = Math.sqrt(sum / samples.length); const next = Math.min(5, Math.max(0, Math.ceil((rms - .018) * 45)));
      setLevel(next); const speaking = rms > .045;
      if (speaking !== speakingRef.current) { speakingRef.current = speaking; onSpeakingChange?.(speaking); }
      frame = requestAnimationFrame(read);
    };
    read(); return () => { cancelAnimationFrame(frame); source.disconnect(); analyser.disconnect(); if (speakingRef.current) onSpeakingChange?.(false); };
  }, [stream, enabled, onSpeakingChange]);
  return <span className={`voice-meter ${level ? 'detecting' : ''}`} role="meter" aria-label={label} aria-valuenow={level} aria-valuemin="0" aria-valuemax="5">{[1, 2, 3, 4, 5].map((bar) => <i className={bar <= level ? 'on' : ''} key={bar} />)}</span>;
}

function VideoSurface({ stream, name, avatarSeed, avatar = '', membership, muted = false, playAudio = true, speaking = false, handRaised = false, presentation = false, mirrored = false }) {
  const videoRef = useRef(null); const audioRef = useRef(null); const resumePlayback = useRef(null);
  const [playbackBlocked, setPlaybackBlocked] = useState(false); const [, refreshMedia] = useState(0);
  useEffect(() => {
    const video = videoRef.current; const audio = audioRef.current;
    if (!video || !audio) return undefined;
    let disposed = false;
    const attemptPlayback = async () => {
      if (disposed) return;
      await video.play().catch(() => {});
      const hasRemoteAudio = !muted && playAudio && Boolean(audio.srcObject?.getAudioTracks().some((track) => track.readyState === 'live'));
      if (!hasRemoteAudio) { setPlaybackBlocked(false); return; }
      try { await audio.play(); if (!disposed) setPlaybackBlocked(false); }
      catch { if (!disposed) setPlaybackBlocked(true); }
    };
    const syncMedia = () => {
      if (disposed) return;
      video.srcObject = stream || null;
      const audioTracks = muted || !playAudio ? [] : (stream?.getAudioTracks() || []).filter((track) => track.readyState === 'live');
      audio.srcObject = audioTracks.length ? new MediaStream(audioTracks) : null;
      refreshMedia((version) => version + 1);
      attemptPlayback();
    };
    resumePlayback.current = attemptPlayback;
    const tracks = stream?.getTracks() || [];
    const trackChanged = () => { syncMedia(); };
    stream?.addEventListener('addtrack', trackChanged); stream?.addEventListener('removetrack', trackChanged);
    tracks.forEach((track) => { track.addEventListener('unmute', trackChanged); track.addEventListener('mute', trackChanged); track.addEventListener('ended', trackChanged); });
    syncMedia();
    return () => {
      disposed = true; resumePlayback.current = null;
      stream?.removeEventListener('addtrack', trackChanged); stream?.removeEventListener('removetrack', trackChanged);
      tracks.forEach((track) => { track.removeEventListener('unmute', trackChanged); track.removeEventListener('mute', trackChanged); track.removeEventListener('ended', trackChanged); });
      video.pause(); audio.pause(); video.srcObject = null; audio.srcObject = null;
    };
  }, [stream, muted, playAudio]);
  useEffect(() => {
    if (!playbackBlocked) return undefined;
    const unlock = () => { resumePlayback.current?.(); };
    window.addEventListener('pointerdown', unlock, true);
    return () => window.removeEventListener('pointerdown', unlock, true);
  }, [playbackBlocked]);
  const hasVideo = Boolean(stream?.getVideoTracks().some((track) => track.enabled && track.readyState === 'live'));
  return <div className={`video-surface ${presentation ? 'presentation' : ''} ${mirrored ? 'mirrored' : ''} ${speaking ? 'speaking' : ''} ${hasVideo ? 'has-video' : 'audio-only-surface'}`}>
    <video className={hasVideo ? '' : 'audio-only'} ref={videoRef} autoPlay playsInline muted controls={false} disablePictureInPicture controlsList="nodownload noplaybackrate noremoteplayback" />
    <audio className="remote-audio" ref={audioRef} autoPlay controls={false} preload="auto" />
    {!hasVideo && <ConstellationAvatar className="video-avatar" seed={avatarSeed || name} name={name} src={avatar} membership={membership} />}
    {!muted && playbackBlocked && <button className="resume-audio-button" type="button" onClick={() => resumePlayback.current?.()}><Volume2 /> Activar sonido</button>}
    <span className="video-name">{handRaised && <Hand />} {name}</span>
  </div>;
}

const PRIMARY_ANALYSIS_TOOLS = [
  { id: 'select', label: 'Seleccionar', glyph: '↖' },
  { id: 'pen', label: 'Dibujo libre', glyph: '✎' },
  { id: 'trend-line', label: 'Línea de tendencia', glyph: '╱' },
  { id: 'horizontal-line', label: 'Línea horizontal', glyph: '─' },
  { id: 'vertical-line', label: 'Línea vertical', glyph: '│' },
];
const MORE_ANALYSIS_TOOLS = [
  { group: 'LÍNEAS', tools: [
    { id: 'ray', label: 'Rayo', glyph: '↗' }, { id: 'info-line', label: 'Línea de información', glyph: '↗' },
    { id: 'extended-line', label: 'Línea extendida', glyph: '╱' }, { id: 'trend-angle', label: 'Ángulo de tendencia', glyph: '∠' },
    { id: 'horizontal-ray', label: 'Rayo horizontal', glyph: '→' }, { id: 'cross-line', label: 'Cruce de líneas', glyph: '┼' },
  ] },
  { group: 'CANALES', tools: [
    { id: 'parallel-channel', label: 'Canal paralelo', glyph: '〽' }, { id: 'regression-trend', label: 'Tendencia de regresión', glyph: '▱' },
    { id: 'top-bottom-plane', label: 'Plano superior/inferior', glyph: '≋' }, { id: 'disconnected-channel', label: 'Canal desconectado', glyph: '⌁' },
  ] },
  { group: 'TRIDENTES', tools: [
    { id: 'pitchfork', label: 'Herramienta tridente', glyph: '⋔' }, { id: 'schiff-pitchfork', label: 'Tridente de Schiff', glyph: '⋔' },
    { id: 'modified-schiff-pitchfork', label: 'Tridente de Schiff modificado', glyph: '⋔' },
  ] },
];

function analysisGeometry(stroke) {
  const points = stroke.points || []; const a = points[0]; const b = points[points.length - 1] || a;
  if (!a || !b) return [];
  const dx = b.x - a.x || .001; const dy = b.y - a.y || .001; const length = Math.hypot(dx, dy) || 1;
  const nx = -dy / length * 38; const ny = dx / length * 38;
  const far = (direction) => ({ x: a.x + dx * direction * 2200 / Math.max(Math.abs(dx), Math.abs(dy), 1), y: a.y + dy * direction * 2200 / Math.max(Math.abs(dx), Math.abs(dy), 1) });
  switch (stroke.tool) {
    case 'horizontal-line': return [[[0, a.y], [1000, a.y]]];
    case 'horizontal-ray': return [[[a.x, a.y], [1000, a.y]]];
    case 'vertical-line': return [[[a.x, 0], [a.x, 1000]]];
    case 'cross-line': return [[[0, a.y], [1000, a.y]], [[a.x, 0], [a.x, 1000]]];
    case 'ray': case 'info-line': return [[[a.x, a.y], [far(1).x, far(1).y]]];
    case 'extended-line': { const start = far(-1); const end = far(1); return [[[start.x, start.y], [end.x, end.y]]]; }
    case 'trend-angle': return [[[a.x, a.y], [b.x, b.y]], [[a.x, a.y], [b.x, a.y]]];
    case 'parallel-channel': case 'regression-trend': case 'top-bottom-plane': case 'disconnected-channel': return [
      [[a.x + nx, a.y + ny], [b.x + nx, b.y + ny]], [[a.x, a.y], [b.x, b.y]], [[a.x - nx, a.y - ny], [b.x - nx, b.y - ny]],
    ];
    case 'pitchfork': case 'schiff-pitchfork': case 'modified-schiff-pitchfork': return [
      [[a.x, a.y], [b.x, b.y]], [[a.x, a.y], [b.x + nx, b.y + ny]], [[a.x, a.y], [b.x - nx, b.y - ny]],
    ];
    default: return [points.map((point) => [point.x, point.y])];
  }
}

function AnnotationShape({ stroke, selected, selectable, onPointerDown, onResizeStart }) {
  const lines = analysisGeometry(stroke); const dash = stroke.tool === 'disconnected-channel' ? '12 9' : undefined;
  const minX = Math.min(...stroke.points.map((point) => point.x)); const minY = Math.min(...stroke.points.map((point) => point.y)); const maxX = Math.max(...stroke.points.map((point) => point.x)); const maxY = Math.max(...stroke.points.map((point) => point.y));
  return <g className={`annotation-shape ${selected ? 'selected' : ''}`} data-stroke-id={stroke.id} onPointerDown={onPointerDown}>
    {lines.map((line, index) => <polyline key={index} points={line.map(([x, y]) => `${x},${y}`).join(' ')} fill="none" stroke={stroke.color} strokeWidth={stroke.width || 2.5} strokeDasharray={dash} strokeLinecap="round" strokeLinejoin="round" vectorEffect="non-scaling-stroke" />)}
    {selectable && lines.map((line, index) => <polyline className="annotation-hit-area" key={`hit-${index}`} points={line.map(([x, y]) => `${x},${y}`).join(' ')} fill="none" stroke="transparent" strokeWidth="18" vectorEffect="non-scaling-stroke" />)}
    {selected && <><rect className="annotation-selection-box" x={minX - 8} y={minY - 8} width={Math.max(16, maxX - minX + 16)} height={Math.max(16, maxY - minY + 16)} /><circle className="annotation-resize-handle" cx={maxX + 8} cy={maxY + 8} r="7" onPointerDown={(event) => onResizeStart(event, stroke)} /></>}
  </g>;
}

function CollaborationOverlay({ active, mode, tool = 'pen', color, strokes, cursors, aspectRatio = 16 / 9, onPoint, onChange, onDelete, onSelectionChange, onFinish }) {
  const ref = useRef(null); const drawing = useRef(null); const dragging = useRef(null); const resizing = useRef(null); const lastSent = useRef(0); const [selectedId, setSelectedId] = useState(null); const [frame, setFrame] = useState(null);
  useEffect(() => {
    const stage = ref.current?.parentElement; if (!stage) return undefined; const video = stage.querySelector('.video-surface.presentation video');
    const align = () => { const width = stage.clientWidth; const height = stage.clientHeight; if (!width || !height) return; const measuredRatio = video?.videoWidth && video?.videoHeight ? video.videoWidth / video.videoHeight : 0; const ratio = measuredRatio || (Number.isFinite(aspectRatio) && aspectRatio > 0 ? aspectRatio : 16 / 9); const fittedWidth = Math.min(width, height * ratio); const fittedHeight = Math.min(height, width / ratio); setFrame({ left: (width - fittedWidth) / 2, top: (height - fittedHeight) / 2, width: fittedWidth, height: fittedHeight }); };
    const observer = typeof ResizeObserver === 'function' ? new ResizeObserver(align) : null; observer?.observe(stage); video?.addEventListener('loadedmetadata', align); video?.addEventListener('resize', align); align();
    return () => { observer?.disconnect(); video?.removeEventListener('loadedmetadata', align); video?.removeEventListener('resize', align); };
  }, [aspectRatio]);
  const pointFor = (event) => { const rect = ref.current.getBoundingClientRect(); return { x: Math.max(0, Math.min(1000, (event.clientX - rect.left) / rect.width * 1000)), y: Math.max(0, Math.min(1000, (event.clientY - rect.top) / rect.height * 1000)) }; };
  useEffect(() => {
    if (!selectedId) return undefined;
    const remove = (event) => { if (event.key !== 'Delete' && event.key !== 'Backspace') return; event.preventDefault(); onDelete?.(selectedId); setSelectedId(null); onSelectionChange?.(null); };
    window.addEventListener('keydown', remove); return () => window.removeEventListener('keydown', remove);
  }, [selectedId, onDelete, onSelectionChange]);
  const down = (event) => {
    if (!active) return; event.preventDefault(); event.currentTarget.setPointerCapture(event.pointerId);
    if (mode === 'draw' && tool === 'select') { setSelectedId(null); onSelectionChange?.(null); return; }
    const point = pointFor(event); const id = crypto.randomUUID(); drawing.current = mode === 'draw' ? id : null;
    onPoint({ mode, strokeId: id, point, start: true, color, tool });
  };
  const move = (event) => {
    if (!active) return;
    if (resizing.current) {
      const point = pointFor(event); const { stroke, minX, minY, width, height } = resizing.current;
      const scaleX = Math.max(.08, (point.x - minX) / width); const scaleY = Math.max(.08, (point.y - minY) / height);
      onChange?.({ ...stroke, points: stroke.points.map((item) => ({ x: Math.max(0, Math.min(1000, minX + (item.x - minX) * scaleX)), y: Math.max(0, Math.min(1000, minY + (item.y - minY) * scaleY)) })) }); return;
    }
    if (dragging.current) {
      const point = pointFor(event); const dx = point.x - dragging.current.start.x; const dy = point.y - dragging.current.start.y;
      onChange?.({ ...dragging.current.stroke, points: dragging.current.stroke.points.map((item) => ({ x: Math.max(0, Math.min(1000, item.x + dx)), y: Math.max(0, Math.min(1000, item.y + dy)) })) }); return;
    }
    if (mode === 'draw' && !drawing.current) return;
    const now = performance.now(); if (now - lastSent.current < 24) return; lastSent.current = now;
    onPoint({ mode, strokeId: drawing.current, point: pointFor(event), start: false, color, tool });
  };
  const up = (event) => { if (drawing.current) onFinish?.(drawing.current); drawing.current = null; dragging.current = null; resizing.current = null; event.currentTarget.releasePointerCapture?.(event.pointerId); };
  const startDrag = (event, stroke) => { if (tool !== 'select') return; event.stopPropagation(); event.preventDefault(); setSelectedId(stroke.id); onSelectionChange?.(stroke.id); onChange?.(stroke); dragging.current = { stroke, start: pointFor(event) }; ref.current?.focus(); ref.current?.setPointerCapture?.(event.pointerId); };
  const startResize = (event, stroke) => { event.stopPropagation(); event.preventDefault(); const minX = Math.min(...stroke.points.map((point) => point.x)); const minY = Math.min(...stroke.points.map((point) => point.y)); const maxX = Math.max(...stroke.points.map((point) => point.x)); const maxY = Math.max(...stroke.points.map((point) => point.y)); resizing.current = { stroke, minX, minY, width: Math.max(1, maxX - minX), height: Math.max(1, maxY - minY) }; ref.current?.focus(); ref.current?.setPointerCapture?.(event.pointerId); };
  return <svg ref={ref} tabIndex="0" className={`collaboration-overlay ${active ? 'active' : ''} tool-${tool}`} style={frame || undefined} viewBox="0 0 1000 1000" preserveAspectRatio="none" onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}>
    {strokes.map((stroke) => <AnnotationShape key={stroke.id} stroke={stroke} selected={selectedId === stroke.id} selectable={tool === 'select'} onPointerDown={(event) => startDrag(event, stroke)} onResizeStart={startResize} />)}
    {Object.entries(cursors).map(([peerId, cursor]) => <g className="remote-cursor" key={peerId} transform={`translate(${cursor.x} ${cursor.y})`}><path d="M0 0L0 25L7 18L13 31L19 28L13 16L23 15Z" fill={cursor.color || '#b98cff'} stroke="#08070a" strokeWidth="2" /><text x="20" y="31">{cursor.name || 'Participante'}</text></g>)}
  </svg>;
}

function AnalysisToolRail({ tool, open, disabled, onToggle, onSelect }) {
  return <div className="analysis-tool-rail glass" aria-label="Herramientas de análisis">
    {PRIMARY_ANALYSIS_TOOLS.map((item) => <button type="button" className={tool === item.id ? 'active' : ''} disabled={disabled} title={item.label} aria-label={item.label} key={item.id} onClick={() => onSelect(item.id)}><span>{item.glyph}</span></button>)}
    <button type="button" className={open ? 'active' : ''} disabled={disabled} title="Más herramientas" aria-label="Más herramientas" onClick={onToggle}><Plus /></button>
    {open && <div className="analysis-tool-menu glass">{MORE_ANALYSIS_TOOLS.map((group) => <section key={group.group}><p>{group.group}</p>{group.tools.map((item) => <button type="button" className={tool === item.id ? 'active' : ''} key={item.id} onClick={() => onSelect(item.id)}><span>{item.glyph}</span>{item.label}</button>)}</section>)}</div>}
  </div>;
}

function CollaborationRequestModal({ request, onRespond }) {
  if (!request) return null;
  return <div className="modal-backdrop"><section className="collaboration-request glass" role="dialog" aria-modal="true" aria-labelledby="collaboration-request-title">
    <span className="collaboration-request-icon">{request.mode === 'draw' ? <Pencil /> : <MousePointer2 />}</span>
    <p className="eyebrow">PERMISO DE COLABORACIÓN</p><h2 id="collaboration-request-title">{request.name} solicita {request.mode === 'draw' ? 'dibujar' : 'control guiado'}</h2>
    <p>{request.mode === 'draw' ? 'Podrá anotar sobre tu pantalla compartida.' : 'Podrá señalar con un puntero sobre tu pantalla. El navegador no le permite pulsar ni escribir dentro de tus aplicaciones.'}</p>
    <div className="modal-actions"><button className="secondary-button" onClick={() => onRespond(false)}>Rechazar</button><button className="primary-button" onClick={() => onRespond(true)}><Check /> Permitir durante esta presentación</button></div>
  </section></div>;
}

function MeetingConfirmationModal({ confirmation, busy, onCancel, onConfirm }) {
  if (!confirmation) return null;
  return <div className="modal-backdrop meeting-confirm-backdrop" onMouseDown={onCancel}><section className="meeting-confirm-modal glass" role="dialog" aria-modal="true" aria-labelledby="meeting-confirm-title" onMouseDown={(event) => event.stopPropagation()}>
    <span className={`meeting-confirm-icon ${confirmation.danger ? 'danger' : ''}`}>{confirmation.danger ? <Trash2 /> : <RotateCcw />}</span>
    <p className="eyebrow">CONFIRMAR ACCIÓN</p><h2 id="meeting-confirm-title">{confirmation.title}</h2><p>{confirmation.body}</p>
    <div className="modal-actions"><button className="secondary-button" type="button" disabled={busy} onClick={onCancel}>Cancelar</button><button className={`primary-button ${confirmation.danger ? 'danger' : ''}`} type="button" disabled={busy} onClick={onConfirm}>{busy ? 'Procesando…' : confirmation.confirmLabel}</button></div>
  </section></div>;
}

function sanitizeAnnotationStrokes(strokes) {
  if (!Array.isArray(strokes)) return [];
  return strokes.slice(-200).flatMap((stroke) => {
    if (!/^[0-9a-f-]{16,64}$/i.test(stroke?.id || '') || !Array.isArray(stroke.points)) return [];
    const points = stroke.points.slice(-2000).filter((point) => Number.isFinite(point?.x) && Number.isFinite(point?.y) && point.x >= 0 && point.x <= 1000 && point.y >= 0 && point.y <= 1000);
    if (!points.length) return [];
    const allowedTools = new Set(['pen', ...PRIMARY_ANALYSIS_TOOLS.map((item) => item.id), ...MORE_ANALYSIS_TOOLS.flatMap((group) => group.tools.map((item) => item.id))]);
    return [{ id: stroke.id, tool: allowedTools.has(stroke.tool) ? stroke.tool : 'pen', color: /^#[0-9a-f]{6}$/i.test(stroke.color || '') ? stroke.color : '#ffcf5a', width: 2.5, points }];
  });
}

function waitForVideoMetadata(video) {
  if (video.videoWidth && video.videoHeight) return Promise.resolve();
  return new Promise((resolve, reject) => {
    const timeout = setTimeout(() => { cleanup(); reject(new Error('La pantalla seleccionada no entregó imagen. Intenta compartirla nuevamente.')); }, 5000);
    const ready = () => { if (!video.videoWidth || !video.videoHeight) return; cleanup(); resolve(); };
    const failed = () => { cleanup(); reject(new Error('No fue posible leer la pantalla seleccionada.')); };
    const cleanup = () => { clearTimeout(timeout); video.removeEventListener('loadedmetadata', ready); video.removeEventListener('resize', ready); video.removeEventListener('error', failed); };
    video.addEventListener('loadedmetadata', ready); video.addEventListener('resize', ready); video.addEventListener('error', failed); ready();
  });
}

function canCaptureDisplay() {
  return Boolean(navigator.mediaDevices?.getDisplayMedia || navigator.getDisplayMedia || (/Firefox/i.test(navigator.userAgent) && navigator.mediaDevices?.getUserMedia));
}

function meetingVideoProfile() {
  const mobile = !isDesktopMeetingDevice();
  const memory = Number(navigator.deviceMemory) || (mobile ? 4 : 8);
  const cores = Number(navigator.hardwareConcurrency) || (mobile ? 4 : 8);
  if (mobile) return { width: 960, height: 540, frameRate: 30, smoothing: 'medium' };
  if (memory <= 4 || cores <= 4) return { width: 1280, height: 720, frameRate: 24, smoothing: 'medium' };
  if (memory < 8 || cores < 8) return { width: 1920, height: 1080, frameRate: 30, smoothing: 'high' };
  return { width: 2560, height: 1440, frameRate: 30, smoothing: 'high' };
}

function startMeetingVideoRender(video, frameRate, render) {
  let stopped = false; let handle = 0; let lastFrame = 0; const interval = 1000 / frameRate;
  const next = () => {
    if (stopped) return;
    if (typeof video.requestVideoFrameCallback === 'function') handle = video.requestVideoFrameCallback(frame);
    else handle = requestAnimationFrame(frame);
  };
  const frame = (time = performance.now()) => {
    if (stopped) return;
    if (!lastFrame || time - lastFrame >= interval - 1) { lastFrame = time; render(); }
    next();
  };
  render(); next();
  return () => { stopped = true; if (typeof video.cancelVideoFrameCallback === 'function') video.cancelVideoFrameCallback(handle); else cancelAnimationFrame(handle); };
}

function stopMeetingVideoRender(renderLoop) {
  renderLoop.current?.(); renderLoop.current = null;
}

async function requestDisplayCapture(options) {
  const capture = navigator.mediaDevices?.getDisplayMedia?.bind(navigator.mediaDevices) || navigator.getDisplayMedia?.bind(navigator);
  let lastError = null;
  if (capture) {
    const mobile = matchMedia('(max-width: 1000px), (pointer: coarse)').matches; const attempts = mobile ? [{ video: true }, { video: true, audio: true }, options] : [options, { video: true, audio: true }, { video: true }];
    for (const constraints of attempts) {
      try { return await capture(constraints); }
      catch (error) {
        lastError = error;
        if (['NotAllowedError', 'AbortError', 'SecurityError'].includes(error?.name)) throw error;
      }
    }
  }
  if (/Firefox/i.test(navigator.userAgent) && navigator.mediaDevices?.getUserMedia) {
    try {
      const legacy = await navigator.mediaDevices.getUserMedia({ video: { mediaSource: 'screen' }, audio: false });
      const settings = legacy.getVideoTracks()[0]?.getSettings?.() || {};
      if (settings.displaySurface || settings.mediaSource === 'screen') return legacy;
      legacy.getTracks().forEach((track) => track.stop());
    } catch (error) { lastError = lastError || error; }
  }
  throw lastError || new Error('El sistema no habilitó la captura de pantalla para este navegador o PWA. Revisa el permiso de grabación de pantalla del dispositivo.');
}

async function createSharedAudioMixer(displayStream, microphoneStream) {
  const displayTracks = (displayStream?.getAudioTracks() || []).filter((track) => track.readyState === 'live');
  const microphoneTracks = (microphoneStream?.getAudioTracks() || []).filter((track) => track.readyState === 'live');
  const tracks = [...displayTracks, ...microphoneTracks]
    .filter((track, index, items) => track.readyState === 'live' && items.findIndex((item) => item.id === track.id) === index);
  const fallbackMicrophones = microphoneTracks.map((track) => {
    const native = longRangeMicrophoneSources.get(track);
    if (!native || native.readyState !== 'live') return track;
    native.enabled = track.enabled; return native;
  });
  const fallbackTrack = fallbackMicrophones.find((track) => track.enabled) || displayTracks.find((track) => track.enabled) || fallbackMicrophones[0] || displayTracks[0] || null;
  if (!tracks.length) return { track: null, close() {} };
  if (tracks.length === 1) return { track: fallbackTrack, fallbackTrack, close() {} };
  const Context = window.AudioContext || window.webkitAudioContext;
  if (!Context) return { track: fallbackTrack, fallbackTrack, close() {} };

  const context = meetingAudioContext();
  if (!context) return { track: fallbackTrack, fallbackTrack, close() {} };
  const destination = context.createMediaStreamDestination(); const mixInput = context.createGain(); const voiceGain = context.createGain(); const sharedSoundGain = context.createGain(); const sources = []; let stateHandler = null; let closed = false;
  voiceGain.gain.value = 1; sharedSoundGain.gain.value = .34;
  const compressor = context.createDynamicsCompressor(); compressor.threshold.value = -16; compressor.knee.value = 10; compressor.ratio.value = 4; compressor.attack.value = .004; compressor.release.value = .18;
  const limiter = context.createDynamicsCompressor(); limiter.threshold.value = -1; limiter.knee.value = 0; limiter.ratio.value = 20; limiter.attack.value = .001; limiter.release.value = .08;
  voiceGain.connect(mixInput); sharedSoundGain.connect(mixInput);
  mixInput.connect(compressor).connect(limiter).connect(destination);
  displayTracks.forEach((track) => { const source = context.createMediaStreamSource(new MediaStream([track])); source.connect(sharedSoundGain); sources.push(source); });
  microphoneTracks.forEach((track) => { const source = context.createMediaStreamSource(new MediaStream([track])); source.connect(voiceGain); sources.push(source); });
  const mixedTrack = destination.stream.getAudioTracks()[0] || null;
  const notifyState = () => { if (!closed) stateHandler?.(context.state === 'running'); };
  const resume = async () => { if (closed) return; keepMeetingAudioAlive(); if (context.state !== 'running') await context.resume?.().catch(() => {}); notifyState(); };
  const stateChanged = () => { notifyState(); if (context.state === 'suspended') resume(); };
  const visibilityChanged = () => { resume(); };
  const keepAliveTimer = setInterval(() => { if (document.hidden) resume(); }, 2500);
  context.addEventListener('statechange', stateChanged);
  window.addEventListener('focus', resume); window.addEventListener('pageshow', resume); window.addEventListener('pagehide', resume); window.addEventListener('pointerdown', resume, true); window.addEventListener('keydown', resume, true); document.addEventListener('visibilitychange', visibilityChanged);
  await resume();
  return {
    track: context.state === 'running' && mixedTrack ? mixedTrack : fallbackTrack,
    mixedTrack,
    fallbackTrack,
    setStateHandler(handler) { stateHandler = typeof handler === 'function' ? handler : null; },
    close() {
      closed = true; stateHandler = null; clearInterval(keepAliveTimer); context.removeEventListener('statechange', stateChanged);
      window.removeEventListener('focus', resume); window.removeEventListener('pageshow', resume); window.removeEventListener('pagehide', resume); window.removeEventListener('pointerdown', resume, true); window.removeEventListener('keydown', resume, true); document.removeEventListener('visibilitychange', visibilityChanged);
      sources.forEach((source) => source.disconnect()); voiceGain.disconnect(); sharedSoundGain.disconnect(); mixInput.disconnect(); compressor.disconnect(); limiter.disconnect();
      destination.stream.getTracks().forEach((track) => track.stop());
    },
  };
}

function PrivacyMaskEditor({ stream, initialMasks, onConfirm, onCancel }) {
  const videoRef = useRef(null); const stageRef = useRef(null); const drag = useRef(null);
  const defaultMasks = [{ id: 'names-bottom', x: 0, y: 86, w: 100, h: 14 }];
  const [masks, setMasks] = useState(Array.isArray(initialMasks) && initialMasks.length ? initialMasks : defaultMasks);
  useEffect(() => { if (videoRef.current) videoRef.current.srcObject = stream; }, [stream]);
  const start = (event, id, mode) => { const rect = stageRef.current.getBoundingClientRect(); const mask = masks.find((item) => item.id === id); drag.current = { id, mode, clientX: event.clientX, clientY: event.clientY, rect, ...mask }; event.currentTarget.setPointerCapture(event.pointerId); };
  const move = (event) => {
    const state = drag.current; if (!state) return; const dx = (event.clientX - state.clientX) / state.rect.width * 100; const dy = (event.clientY - state.clientY) / state.rect.height * 100;
    setMasks((items) => items.map((item) => item.id !== state.id ? item : state.mode === 'resize'
      ? { ...item, w: Math.max(8, Math.min(100 - state.x, state.w + dx)), h: Math.max(4, Math.min(100 - state.y, state.h + dy)) }
      : { ...item, x: Math.max(0, Math.min(100 - state.w, state.x + dx)), y: Math.max(0, Math.min(100 - state.h, state.y + dy)) }));
  };
  const addMask = () => setMasks((items) => items.length >= 8 ? items : [...items, { id: crypto.randomUUID(), x: 25, y: 40, w: 50, h: 10 }]);
  return <div className="modal-backdrop"><div className="crop-modal privacy-mask-modal glass" role="dialog" aria-modal="true">
    <div className="modal-title"><div><p className="eyebrow">PRIVACIDAD OPCIONAL</p><h2>Cubre nombres y datos privados</h2></div><button className="icon-button" onClick={onCancel}><X /></button></div>
    <p className="muted">Las franjas se integran en los píxeles del video antes de transmitir. Los participantes no pueden ocultarlas ni retirarlas.</p>
    <div className="crop-stage privacy-mask-stage" ref={stageRef}><video ref={videoRef} autoPlay muted playsInline />{masks.map((mask) => <div className="privacy-redaction" key={mask.id} style={{ left: `${mask.x}%`, top: `${mask.y}%`, width: `${mask.w}%`, height: `${mask.h}%` }} onPointerDown={(event) => start(event, mask.id, 'move')} onPointerMove={move} onPointerUp={() => { drag.current = null; }}><span>DATOS PROTEGIDOS</span><i onPointerDown={(event) => { event.stopPropagation(); start(event, mask.id, 'resize'); }} onPointerMove={move} onPointerUp={() => { drag.current = null; }} /></div>)}</div>
    <div className="privacy-mask-actions"><button className="secondary-button" onClick={addMask} disabled={masks.length >= 8}><Plus /> Agregar cobertura</button><small>{masks.length} zona{masks.length === 1 ? '' : 's'} permanente{masks.length === 1 ? '' : 's'} en esta transmisión</small></div>
    <div className="modal-actions"><button className="secondary-button" onClick={onCancel}>Cancelar</button><button className="primary-button" onClick={() => onConfirm(masks)}><ShieldCheck /> Compartir con privacidad</button></div>
  </div></div>;
}

function CropEditor({ stream, initialCrop, onConfirm, onCancel }) {
  const videoRef = useRef(null); const stageRef = useRef(null); const drag = useRef(null);
  const [crop, setCrop] = useState(initialCrop || { x: 12, y: 12, w: 64, h: 62 });
  useEffect(() => { if (videoRef.current) videoRef.current.srcObject = stream; }, [stream]);
  const start = (event, mode = 'move') => { const r = stageRef.current.getBoundingClientRect(); drag.current = { mode, x: event.clientX, y: event.clientY, w: crop.w, h: crop.h, left: crop.x, top: crop.y, rw: r.width, rh: r.height }; event.currentTarget.setPointerCapture(event.pointerId); };
  const move = (event) => { if (!drag.current) return; const d = drag.current; const dx = (event.clientX - d.x) / d.rw * 100; const dy = (event.clientY - d.y) / d.rh * 100; if (d.mode === 'resize') setCrop((current) => ({ ...current, w: Math.max(12, Math.min(100 - d.left, d.w + dx)), h: Math.max(12, Math.min(100 - d.top, d.h + dy)) })); else setCrop((current) => ({ ...current, x: Math.max(0, Math.min(100 - current.w, d.left + dx)), y: Math.max(0, Math.min(100 - current.h, d.top + dy)) })); };
  return <div className="modal-backdrop"><div className="crop-modal glass" role="dialog" aria-modal="true">
    <div className="modal-title"><div><p className="eyebrow">ÁREA PERSONALIZADA</p><h2>Encuadra lo que quieres compartir</h2></div><button className="icon-button" onClick={onCancel}><X /></button></div>
    <p className="muted">El recorte se guardará en este navegador. Después de recargar solo tendrás que autorizar nuevamente la pantalla.</p>
    <div className="crop-stage" ref={stageRef}><video ref={videoRef} autoPlay muted playsInline /><div className="crop-shade" /><div className="crop-box" style={{ left: `${crop.x}%`, top: `${crop.y}%`, width: `${crop.w}%`, height: `${crop.h}%` }} onPointerDown={(event) => start(event, 'move')} onPointerMove={move} onPointerUp={() => { drag.current = null; }}><span className="crop-size">{Math.round(crop.w)}% × {Math.round(crop.h)}%</span><span className="crop-handle" onPointerDown={(event) => { event.stopPropagation(); start(event, 'resize'); }} onPointerMove={move} onPointerUp={() => { drag.current = null; }} /></div></div>
    <div className="modal-actions"><button className="secondary-button" onClick={onCancel}>Cancelar</button><button className="primary-button" onClick={() => onConfirm(crop)}>Compartir esta área</button></div>
  </div></div>;
}

export function MeetingLobby({ busy, meetings, initialCode, onCreate, onJoin, onResume, onRestart, onRemove, canCreate }) {
  const [tab, setTab] = useState(initialCode || !canCreate ? 'join' : 'create');
  const [create, setCreate] = useState({ title: '', password: '', waitingRoom: true });
  const [join, setJoin] = useState({ roomCode: initialCode, password: '' });
  const [historyNow, setHistoryNow] = useState(Date.now());
  useEffect(() => { const timer = setInterval(() => setHistoryNow(Date.now()), 1000); return () => clearInterval(timer); }, []);
  const visibleMeetings = meetings.filter((item) => {
    if (item.status !== 'ENDED') return false;
    if (!item.scheduledEndsAt) return true;
    const closedAt = new Date(item.endedAt || item.scheduledEndsAt).getTime();
    return Number.isFinite(closedAt) && historyNow - closedAt < 60_000;
  });
  return <div className="meeting-lobby">
    <header className="meeting-hub-head"><div><p className="meeting-hub-kicker"><span /> GALAXY MEET</p><h1>Reuniones, sin distancia.</h1><p>Tu comunidad. Una conversación. Todo más cerca.</p></div><span className="meeting-hub-caption"><ShieldCheck size={15} />Tu espacio de encuentro</span></header>
    <div className="meeting-lobby-layout">
      <section className="meeting-lobby-visual" aria-label="Comparte con tu comunidad"><div className="meeting-lens-scene" aria-hidden="true"><div className="meeting-lens-halo" /><div className="meeting-lens-window back" /><div className="meeting-lens-window front"><span className="meeting-lens-toolbar"><i /><i /><i /></span><span className="meeting-lens-icon"><Video strokeWidth={1.1} /></span><span className="meeting-lens-line" /></div><span className="meeting-lens-float"><MonitorUp strokeWidth={1.3} /></span></div><div className="meeting-visual-copy"><span className="meeting-visual-label">MENOS DISTANCIA. MÁS IDEAS.</span><h2>El valor está<br />en conectar.</h2><p>Analiza el mercado, comparte tu pantalla y dale espacio a una buena conversación.</p><div className="meeting-feature-list"><span><Mic size={15} />Voz y video</span><span><MonitorUp size={15} />Pantalla compartida</span></div></div></section>
      <section className="meeting-lobby-card">
        <div className="meeting-lobby-tabs" role="group" aria-label="Acceso a reuniones">{canCreate && <button type="button" disabled={busy} aria-pressed={tab === 'create'} className={tab === 'create' ? 'active' : ''} onClick={() => setTab('create')}><Plus size={15} />Crear reunión</button>}<button type="button" disabled={busy} aria-pressed={tab === 'join'} className={tab === 'join' ? 'active' : ''} onClick={() => setTab('join')}><LogIn size={15} />Unirse</button></div>
        <div className="meeting-form-heading"><span className="meeting-form-icon">{tab === 'create' ? <Video size={23} strokeWidth={1.5} /> : <LogIn size={23} strokeWidth={1.5} />}</span><h2>{tab === 'create' ? 'Tu sala, a tu manera.' : 'Entra a la conversación.'}</h2><p>{tab === 'create' ? 'Ponle un nombre y elige cómo recibir a tus invitados.' : 'Introduce el código que compartieron contigo.'}</p></div>
        {tab === 'create' ? <form aria-label="Crear una reunión" aria-busy={busy} onSubmit={(event) => { event.preventDefault(); if (!busy) onCreate(create); }}><label>Título<input required maxLength={140} disabled={busy} value={create.title} onChange={(event) => setCreate({ ...create, title: event.target.value })} placeholder="Por ejemplo, análisis de Nueva York" /></label><label>Contraseña <span className="meeting-field-optional">Opcional</span><input type="password" minLength="6" disabled={busy} autoComplete="new-password" value={create.password} onChange={(event) => setCreate({ ...create, password: event.target.value })} placeholder="Mínimo 6 caracteres" /></label><label className="meeting-check"><span><strong>Sala de espera</strong><small>Tú decides quién entra.</small></span><input type="checkbox" checked={create.waitingRoom} disabled={busy} onChange={(event) => setCreate({ ...create, waitingRoom: event.target.checked })} /></label><button className="primary-button meeting-submit" disabled={busy}><span>{busy ? 'Preparando tu sala…' : 'Crear e iniciar'}</span><ArrowRight size={17} /></button></form>
          : <form aria-label="Unirse a una reunión" aria-busy={busy} onSubmit={(event) => { event.preventDefault(); if (!busy) onJoin(join); }}><label>Código de reunión<input required disabled={busy} value={join.roomCode} autoCapitalize="characters" autoComplete="off" spellCheck={false} onChange={(event) => setJoin({ ...join, roomCode: event.target.value.toUpperCase() })} placeholder="ABCD-1234" /></label><label>Contraseña <span className="meeting-field-optional">Si te la solicitaron</span><input type="password" disabled={busy} autoComplete="current-password" value={join.password} onChange={(event) => setJoin({ ...join, password: event.target.value })} placeholder="Contraseña de la sala" /></label><div className="meeting-join-note"><Lock size={14} /><span>También puedes entrar desde el enlace de invitación que recibiste.</span></div><button className="primary-button meeting-submit" disabled={busy}><span>{busy ? 'Conectando…' : 'Entrar a la reunión'}</span><ArrowRight size={17} /></button></form>}
        <p className="meeting-form-footnote"><Users size={13} />Los permisos de cámara y micrófono se solicitan al entrar.</p>
      </section>
    </div>
    <section className="meeting-history"><div className="panel-heading"><span>Mis reuniones</span><span className="count-pill">{visibleMeetings.length}</span></div>{visibleMeetings.length ? visibleMeetings.map((item) => {
      const ended = item.status === 'ENDED';
      return <div className={`meeting-history-item ${ended ? 'ended' : ''}`} key={item.id}>
        <button className="meeting-history-main" disabled={!item.roomCode || ended} onClick={() => onResume(item)}><span className={`meeting-status-dot ${item.status.toLowerCase()}`} /><span><strong>{item.title}</strong><small>{ended ? `Finalizada · ${item.host ? 'Tú la creaste' : 'Participaste'}` : `${item.host ? 'Anfitrión' : 'Participante'} · ${item.roomCode || 'Código anterior no disponible'}`}</small></span><LogIn /></button>
        {ended && <div className="meeting-history-actions">{item.host && <button disabled={busy} title="Reiniciar reunión" aria-label={`Reiniciar ${item.title}`} onClick={() => onRestart(item)}><RotateCcw /></button>}<button className="history-delete" disabled={busy} title={item.host ? 'Eliminar reunión definitivamente' : 'Quitar de mi historial'} aria-label={`${item.host ? 'Eliminar' : 'Quitar'} ${item.title}`} onClick={() => onRemove(item)}><Trash2 /></button></div>}
      </div>;
    }) : <div className="meeting-history-empty"><Clock3 size={19} /><span><strong>Todo listo para tu próxima conversación.</strong><small>No hay reuniones finalizadas en tu historial.</small></span></div>}</section>
  </div>;
}

function formatMeetingDuration(startedAt, now) {
  const started = new Date(startedAt).getTime();
  const elapsed = Number.isFinite(started) ? Math.max(0, Math.floor((now - started) / 1000)) : 0;
  const hours = Math.floor(elapsed / 3600); const minutes = Math.floor((elapsed % 3600) / 60); const seconds = elapsed % 60;
  return [hours, minutes, seconds].map((value) => String(value).padStart(2, '0')).join(':');
}

function MeetingDuration({ startedAt }) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    setNow(Date.now());
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, [startedAt]);
  const duration = formatMeetingDuration(startedAt, now);
  const [hours, minutes, seconds] = duration.split(':');
  return <time className="meeting-duration" dateTime={`PT${hours}H${minutes}M${seconds}S`} aria-label={`Duración de la reunión ${duration}`}><Clock3 />{duration}</time>;
}

function messageHue(senderId) {
  const palette = [264, 198, 334, 28, 148, 218, 8, 292]; let hash = 0;
  for (const character of String(senderId || 'galaxy')) hash = ((hash << 5) - hash + character.charCodeAt(0)) | 0;
  return palette[Math.abs(hash) % palette.length];
}

function ChatPanel({ messages, user, participants, replyTo, setReplyTo, onSend, onReact }) {
  const [body, setBody] = useState(''); const [emojiOpen, setEmojiOpen] = useState(false); const [sentPulse, setSentPulse] = useState(false); const endRef = useRef(null); const inputRef = useRef(null); const sentTimer = useRef(null);
  useEffect(() => () => clearTimeout(sentTimer.current), []);
  useEffect(() => { endRef.current?.scrollIntoView({ behavior: 'smooth' }); }, [messages.length]);
  const byId = Object.fromEntries(messages.map((item) => [item.id, item]));
  const insertEmoji = (emoji) => {
    const input = inputRef.current; const start = input?.selectionStart ?? body.length; const end = input?.selectionEnd ?? start;
    const next = `${body.slice(0, start)}${emoji}${body.slice(end)}`.slice(0, 2000); const caret = Math.min(start + emoji.length, next.length);
    setBody(next); setEmojiOpen(false); requestAnimationFrame(() => { input?.focus(); input?.setSelectionRange(caret, caret); });
  };
  const submit = async (event) => {
    event.preventDefault(); const sent = body.trim(); if (!sent) return; setBody(''); setEmojiOpen(false); const delivered = await onSend(sent);
    if (delivered) { setSentPulse(false); requestAnimationFrame(() => setSentPulse(true)); clearTimeout(sentTimer.current); sentTimer.current = setTimeout(() => setSentPulse(false), 650); }
  };
  return <div className="meeting-chat-panel">
    <div className="meeting-chat-scroll">{messages.length ? messages.map((message) => {
      const reply = byId[message.replyToId]; const participant = participants.find((item) => item.userId === message.senderId);
      const sender = message.senderId === user.id ? user : participant;
      return <article className={`meeting-message ${message.senderId === user.id ? 'mine' : ''}`} style={{ '--message-hue': messageHue(message.senderId) }} key={message.id}>
        <ConstellationAvatar className="meeting-message-avatar" seed={message.senderId} name={message.senderName} src={message.senderAvatar || sender?.avatar} membership={membershipForAvatar({ ...sender, username: message.senderUsername || sender?.username, membership: message.senderMembership || sender?.membership })} /><div className="meeting-message-content">
        {reply && <div className="message-reply-preview"><Reply /> <span><strong>{reply.senderName}</strong>{reply.body}</span></div>}
        <header><strong>{message.senderId === user.id ? 'Tú' : message.senderName}</strong><time>{new Date(message.createdAt).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</time></header><p>{message.body}</p>
        <div className="message-actions"><button type="button" onClick={() => setReplyTo(message)}><Reply /> Responder</button>{EMOJIS.slice(0, 3).map((emoji) => <button type="button" className="quick-reaction" key={emoji} onClick={() => onReact(message, emoji)}>{emoji}</button>)}</div>
        {Boolean(message.reactions?.length) && <div className="message-reactions">{message.reactions.map((reaction) => <button type="button" className={reaction.mine ? 'mine' : ''} key={reaction.emoji} onClick={() => onReact(message, reaction.emoji)}>{reaction.emoji} {reaction.count}</button>)}</div>}
        </div>
      </article>;
    }) : <div className="chat-empty"><MessageCircle /><p>El chat comienza aquí.</p></div>}<div ref={endRef} /></div>
    {replyTo && <div className="replying"><Reply /><span>Respondiendo a <strong>{replyTo.senderName}</strong></span><button type="button" onClick={() => setReplyTo(null)}><X /></button></div>}
    <form className={`meeting-message-form ${sentPulse ? 'sent' : ''}`} onSubmit={submit}><div className="message-compose-field"><input ref={inputRef} value={body} onChange={(event) => setBody(event.target.value)} maxLength="2000" placeholder="Escribe un mensaje…" /><button className={`message-emoji-trigger ${emojiOpen ? 'active' : ''}`} type="button" aria-label="Agregar emoji al mensaje" aria-expanded={emojiOpen} onClick={() => setEmojiOpen((open) => !open)}><SmilePlus /></button>{emojiOpen && <div className="message-emoji-picker" role="group" aria-label="Emojis para el mensaje">{MESSAGE_EMOJIS.map((emoji) => <button type="button" aria-label={`Agregar ${emoji}`} key={emoji} onClick={() => insertEmoji(emoji)}>{emoji}</button>)}</div>}</div><button className="icon-button" aria-label="Enviar"><Send /></button></form>
  </div>;
}

function InvitePanel({ members, onlineUserIds, onInviteMany, onClose }) {
  const [selectedIds, setSelectedIds] = useState(() => new Set()); const [sending, setSending] = useState(false);
  const orderedMembers = [...members].sort((left, right) => Number(onlineUserIds.has(right.id)) - Number(onlineUserIds.has(left.id)) || left.name.localeCompare(right.name, 'es'));
  const isSelectable = (member) => onlineUserIds.has(member.id) && member.participantStatus !== 'ADMITTED' && member.invitationStatus !== 'ACCEPTED' && member.invitationStatus !== 'PENDING';
  const availableOnline = orderedMembers.filter(isSelectable); const selectedMembers = availableOnline.filter((member) => selectedIds.has(member.id));
  useEffect(() => {
    setSelectedIds((current) => new Set([...current].filter((id) => members.some((member) => member.id === id && isSelectable(member)))));
  }, [members, onlineUserIds]);
  const toggle = (member) => setSelectedIds((current) => { const next = new Set(current); if (next.has(member.id)) next.delete(member.id); else next.add(member.id); return next; });
  const allOnlineSelected = availableOnline.length > 0 && availableOnline.every((member) => selectedIds.has(member.id));
  const toggleAll = () => setSelectedIds(allOnlineSelected ? new Set() : new Set(availableOnline.map((member) => member.id)));
  const submit = async () => {
    if (!selectedMembers.length || sending) return;
    setSending(true); try { const result = await onInviteMany(selectedMembers); setSelectedIds(new Set(result?.failedIds || [])); } finally { setSending(false); }
  };
  const onlineCount = members.filter((member) => onlineUserIds.has(member.id)).length;
  return <div className="modal-backdrop invite-modal-backdrop"><div className="invite-modal glass" role="dialog" aria-modal="true" aria-labelledby="meeting-invite-title"><div className="modal-title"><div><p className="eyebrow">COMUNIDAD</p><h2 id="meeting-invite-title">Invitar usuarios conectados</h2></div><button className="icon-button" onClick={onClose} aria-label="Cerrar"><X /></button></div>
    <div className="invite-presence-summary"><span className="invite-online-dot" /> <strong>{onlineCount}</strong> {onlineCount === 1 ? 'persona en línea' : 'personas en línea'}<button type="button" disabled={!availableOnline.length} onClick={toggleAll}>{allOnlineSelected ? 'Quitar selección' : 'Seleccionar conectados'}</button></div>
    <div className="invite-list">{orderedMembers.map((member) => {
      const online = onlineUserIds.has(member.id); const accepted = member.participantStatus === 'ADMITTED' || member.invitationStatus === 'ACCEPTED';
      const pending = member.invitationStatus === 'PENDING'; const declined = member.invitationStatus === 'DECLINED'; const selectable = isSelectable(member); const selected = selectedIds.has(member.id);
      const statusText = accepted ? 'Aceptó la invitación' : pending ? member.invitationSeenAt ? 'Vio el modal · aún no responde' : 'Modal pendiente de ver' : declined ? online ? 'Rechazó la invitación · En línea para Reinvitar' : 'Rechazó la invitación · sin conexión' : online ? 'En línea · disponible para invitar' : 'Sin conexión · invitación desactivada';
      return <div className={`person invite-person ${online ? 'online' : 'offline'} ${selected ? 'selected' : ''}`} key={member.id}><span className={`invite-avatar-shell ${online ? 'online' : ''}`}><ConstellationAvatar className="avatar avatar-sm" seed={member.id} name={member.name} src={member.avatar} membership={membershipForAvatar(member)} />{online && <i className="invite-online-dot" title="En línea" />}</span><span className="invite-person-copy"><strong>{member.name}</strong><small>@{member.username}</small><em className={`invite-state ${accepted ? 'accepted' : pending ? 'pending' : declined ? 'declined' : online ? 'online' : 'offline'}`}>{statusText}</em></span><button type="button" className="invite-selector" role="checkbox" aria-checked={selected} aria-label={selectable ? `${selected ? 'Quitar' : 'Seleccionar'} a ${member.name}` : statusText} disabled={!selectable || sending} onClick={() => toggle(member)}>{accepted || pending ? <Check /> : selected ? <Check /> : <Plus />}</button></div>;
    })}{!members.length && <p className="muted">No hay otros usuarios registrados todavía.</p>}</div>
    <div className="invite-batch-actions"><span>{selectedMembers.length ? `${selectedMembers.length} seleccionada${selectedMembers.length === 1 ? '' : 's'}` : 'Selecciona una o varias personas en línea'}</span><button className="primary-button" type="button" disabled={!selectedMembers.length || sending} onClick={submit}><UserPlus /> {sending ? 'Enviando…' : `Invitar${selectedMembers.length ? ` (${selectedMembers.length})` : ''}`}</button></div>
  </div></div>;
}

function GuestLinkModal({ busy, link, onCreate, onCopy, onClose }) {
  const [guestLimit, setGuestLimit] = useState(1);
  const submit = (event) => {
    event.preventDefault();
    const count = Math.max(1, Math.min(100, Number.parseInt(guestLimit, 10) || 1));
    onCreate(count);
  };
  return <div className="modal-backdrop invite-modal-backdrop"><form className="guest-link-modal glass" role="dialog" aria-modal="true" aria-labelledby="guest-link-title" onSubmit={submit}>
    <div className="modal-title"><div><p className="eyebrow">INVITADOS SIN CUENTA</p><h2 id="guest-link-title">{link ? 'Enlace listo para compartir' : 'Crear enlace de acceso directo'}</h2></div><button className="icon-button" type="button" onClick={onClose} aria-label="Cerrar"><X /></button></div>
    {link ? <>
      <p>Este enlace queda guardado en la reunión para que puedas volver a copiarlo y seguir enviándolo.</p>
      <label>Enlace de invitados<input autoFocus readOnly value={link.url} onFocus={(event) => event.target.select()} /></label>
      <small>{link.guestsRemaining} de {link.guestLimit} {link.guestLimit === 1 ? 'acceso disponible' : 'accesos disponibles'}.</small>
      <div className="modal-actions"><button className="secondary-button" type="button" onClick={onClose}>Cerrar</button><button className="primary-button" type="button" disabled={busy} onClick={onCopy}><Copy /> {busy ? 'Comprobando…' : 'Copiar enlace'}</button></div>
    </> : <>
      <p>Indica cuántas personas podrán usar el enlace. Cada invitado escribirá su nombre y entrará directamente, sin usuario ni contraseña.</p>
      <label>Cantidad de invitados<input autoFocus required type="number" min="1" max="100" step="1" value={guestLimit} onChange={(event) => setGuestLimit(event.target.value)} /></label>
      <small>El cupo se aplica únicamente a este enlace y no afecta a los usuarios registrados.</small>
      <div className="modal-actions"><button className="secondary-button" type="button" onClick={onClose}>Cancelar</button><button className="primary-button" disabled={busy}><Copy /> {busy ? 'Creando…' : 'Crear y copiar enlace'}</button></div>
    </>}
  </form></div>;
}

function musicTime(seconds) {
  const safe = Math.max(0, Math.floor(Number(seconds) || 0));
  return `${Math.floor(safe / 60)}:${String(safe % 60).padStart(2, '0')}`;
}

function meetingMusicPosition(state) {
  if (!state?.trackId) return 0;
  return Math.max(0, state.position + (state.playing && state.startedAt ? (Date.now() - state.startedAt) / 1000 : 0));
}

function MeetingMusicPlayer({ tracks, state, canControl, voiceActive, open, onToggleOpen, onCommand, onUpload, uploading }) {
  const audioRef = useRef(null); const playbackStateRef = useRef(state); const appliedStateRef = useRef(null);
  const [duration, setDuration] = useState(0); const [clock, setClock] = useState(Date.now()); const [playbackBlocked, setPlaybackBlocked] = useState(false); const [loadError, setLoadError] = useState(false); const [buffering, setBuffering] = useState(false); const [dragging, setDragging] = useState(false);
  const track = tracks.find((item) => item.id === state.trackId) || null;
  const position = Math.min(duration || Infinity, meetingMusicPosition(state)); const remaining = duration ? Math.max(0, duration - position) : 0;
  playbackStateRef.current = state;

  const synchronizePlayback = async (forceSeek = false) => {
    const audio = audioRef.current; const current = playbackStateRef.current;
    if (!audio || !current?.trackId || audio.readyState < HTMLMediaElement.HAVE_METADATA) return;
    if (!forceSeek && current.playing && audio.readyState < HTMLMediaElement.HAVE_FUTURE_DATA) return;
    const expected = Math.min(Number.isFinite(audio.duration) ? Math.max(0, audio.duration - .05) : Infinity, meetingMusicPosition(current));
    const plan = getMeetingMusicPlaybackPlan(audio.currentTime, expected, forceSeek);
    if (plan.seekTo !== null) {
      try { audio.currentTime = plan.seekTo; } catch {}
    }
    audio.defaultPlaybackRate = 1; audio.playbackRate = 1;
    if (!current.playing) { audio.pause(); setPlaybackBlocked(false); return; }
    if (!audio.paused) return;
    try { await audio.play(); setPlaybackBlocked(false); } catch { setPlaybackBlocked(true); }
  };

  useEffect(() => {
    const audio = audioRef.current; if (!audio) return undefined;
    setLoadError(false); setBuffering(false); setDuration(0); audio.preload = 'auto'; audio.volume = playbackStateRef.current.volume * (voiceActive ? .32 : 1); audio.defaultPlaybackRate = 1; audio.playbackRate = 1; audio.preservesPitch = true; audio.mozPreservesPitch = true; audio.webkitPreservesPitch = true;
    if (!track) { audio.pause(); audio.removeAttribute('src'); audio.load(); return undefined; }
    if (audio.src !== new URL(track.src, location.href).href) { audio.src = track.src; audio.load(); }
    const ready = () => { setDuration(Number.isFinite(audio.duration) ? audio.duration : 0); synchronizePlayback(true); };
    if (audio.readyState >= HTMLMediaElement.HAVE_METADATA) ready(); else audio.addEventListener('loadedmetadata', ready, { once: true });
    return () => audio.removeEventListener('loadedmetadata', ready);
  }, [track?.id]);
  useEffect(() => {
    const previous = appliedStateRef.current; const continuous = isMeetingMusicStateContinuous(previous, state, meetingMusicPosition);
    if (state.syncMode === 'volume' && previous?.trackId === state.trackId && previous?.playing === state.playing) { appliedStateRef.current = state; return; }
    appliedStateRef.current = state; synchronizePlayback(state.syncMode === 'transport' || !continuous);
  }, [track?.id, state.playing, state.position, state.startedAt, state.revision, state.syncMode]);
  useEffect(() => {
    const timer = setInterval(() => { if (canControl) setClock(Date.now()); if (playbackStateRef.current.playing) synchronizePlayback(false); }, 1000);
    const unlock = () => { if (playbackStateRef.current.playing) synchronizePlayback(true); };
    window.addEventListener('galaxy:resume-meeting-audio', unlock);
    return () => { clearInterval(timer); window.removeEventListener('galaxy:resume-meeting-audio', unlock); };
  }, [canControl]);
  useEffect(() => {
    const audio = audioRef.current; if (audio) audio.volume = Math.max(0, Math.min(1, state.volume * (voiceActive ? .32 : 1)));
  }, [state.volume, voiceActive]);
  useEffect(() => {
    if (!playbackBlocked) return undefined;
    const unlock = () => synchronizePlayback(true);
    window.addEventListener('pointerdown', unlock, { capture: true, once: true });
    return () => window.removeEventListener('pointerdown', unlock, true);
  }, [playbackBlocked]);
  useEffect(() => {
    if (!state.playing || tracks.length < 2 || !track) return undefined;
    const index = tracks.findIndex((item) => item.id === track.id); const next = tracks[(index + 1) % tracks.length];
    if (!next?.src || next.id === track.id) return undefined;
    const preload = new Audio(); preload.preload = 'auto'; preload.src = next.src; preload.load();
    return () => { preload.pause(); preload.removeAttribute('src'); preload.load(); };
  }, [state.playing, track?.id, tracks]);
  useEffect(() => () => { const audio = audioRef.current; if (audio) { audio.pause(); audio.playbackRate = 1; } }, []);
  void clock;

  const choose = (trackId) => { if (canControl) onCommand({ type: 'select', trackId }); };
  const seek = (event) => { if (canControl) onCommand({ type: 'seek', position: Number(event.target.value) }); };
  const addFile = (file) => { if (canControl && !uploading && file) onUpload(file); };
  const dropped = (event) => { event.preventDefault(); setDragging(false); addFile(event.dataTransfer.files?.[0]); };
  const audio = <audio ref={audioRef} preload="auto" crossOrigin="anonymous" onEnded={() => canControl && onCommand({ type: 'next' })} onWaiting={() => setBuffering(true)} onCanPlay={() => { setBuffering(false); synchronizePlayback(false); }} onPlaying={() => setBuffering(false)} onError={() => { setBuffering(false); setLoadError(true); }} />;
  if (!canControl) return audio;
  return <><div className={`meeting-music-player ${open ? 'open' : ''} ${state.playing ? 'playing' : ''}`}>
    {audio}
    <button type="button" className="meeting-music-summary" aria-expanded={open} aria-label="Abrir lista de música" onClick={onToggleOpen}><span className="meeting-music-art"><Music2 /></span><span className="meeting-music-copy"><strong>{track?.title || 'Música de la reunión'}</strong><small>{loadError ? 'No se pudo cargar el audio' : track?.artist || (tracks.length ? 'Elige una canción' : 'Canciones pendientes')}</small></span><ListMusic /></button>
    <div className="meeting-music-transport" role="group" aria-label="Controles de música"><button type="button" disabled={!tracks.length} aria-label="Canción anterior" onClick={() => onCommand({ type: 'previous' })}><SkipBack /></button><button type="button" className="meeting-music-play" disabled={!tracks.length} aria-label={state.playing ? 'Pausar música' : 'Reproducir música'} onClick={() => onCommand({ type: 'toggle' })}>{state.playing ? <Pause /> : <Play />}</button><button type="button" disabled={!tracks.length} aria-label="Siguiente canción" onClick={() => onCommand({ type: 'next' })}><SkipForward /></button></div>
    <div className="meeting-music-progress"><input type="range" min="0" max={duration || 1} step="0.1" value={Number.isFinite(position) ? position : 0} disabled={!track || !duration} aria-label="Posición de la canción" onInput={seek} onChange={() => {}} /><time>{track ? `-${musicTime(remaining)}` : '--:--'}</time></div>
    <label className="meeting-music-volume" title="Volumen para toda la reunión">{state.volume === 0 ? <VolumeX /> : <Volume2 />}<input type="range" min="0" max="1" step="0.02" value={state.volume} aria-label="Volumen de música para toda la reunión" onInput={(event) => onCommand({ type: 'volume', volume: Number(event.currentTarget.value) })} onChange={() => {}} /></label>
    {playbackBlocked && <button type="button" className="meeting-music-unlock" onClick={() => window.dispatchEvent(new Event('galaxy:resume-meeting-audio'))}><Volume2 /> Activar música</button>}
    {open && <div className="meeting-music-playlist"><header><span><ListMusic /><strong>Lista de reproducción</strong></span><small>{buffering ? 'Preparando audio de calidad original…' : 'Tú controlas la música para todos'}</small></header><label className={`meeting-music-upload ${dragging ? 'dragging' : ''} ${uploading ? 'uploading' : ''}`} onDragEnter={(event) => { event.preventDefault(); setDragging(true); }} onDragOver={(event) => event.preventDefault()} onDragLeave={() => setDragging(false)} onDrop={dropped}><input type="file" accept=".mp3,.m4a,.aac,.ogg,.opus,.weba,.webm,.wav,.flac,audio/*" disabled={uploading} onChange={(event) => { addFile(event.target.files?.[0]); event.target.value = ''; }} /><UploadCloud /><span><strong>{uploading ? 'Subiendo canción…' : 'Agrega o arrastra tu canción'}</strong><small>Audio original hasta 100 MB</small></span></label><div>{tracks.map((item, index) => <button type="button" className={item.id === state.trackId ? 'active' : ''} key={item.id} onClick={() => choose(item.id)}><span>{item.cover ? <img src={item.cover} alt="" /> : <Music2 />}</span><span><strong>{item.title}</strong><small>{item.artist || `Canción ${index + 1}`}</small></span>{item.id === state.trackId && state.playing ? <i className="meeting-music-equalizer"><b /><b /><b /></i> : <Play />}</button>)}{!tracks.length && <p>Sube la primera canción para comenzar.</p>}</div></div>}
  </div></>;
}

export default function MeetingStudio({ toast, user, joinRequest, onSessionChange, canCreate = false }) {
  const activeKey = `galaxy_active_meeting_${user.id}`; const cropKey = `galaxy_share_crop_${user.id}`; const mediaKey = `galaxy_meeting_media_${user.id}`; const maskKey = `galaxy_privacy_masks_${user.id}`;
  const sourceStream = useRef(null); const sharingRef = useRef(null); const sharedAudio = useRef(null); const renderLoop = useRef(null); const connection = useRef(null); const mediaRef = useRef(new MediaStream()); const resumed = useRef(0); const resumeMediaRequested = useRef(false); const handledJoinRequest = useRef(null); const lifecycleEpoch = useRef(0); const connectSequence = useRef(0); const entrySequence = useRef(0); const entryInFlight = useRef(null); const backgroundMicrophoneMode = useRef(null);
  const pipVideoRef = useRef(null); const pipPlaceholderRef = useRef(null);
  const collaborationGrants = useRef(new Map()); const collaborationRequestTimes = useRef(new Map()); const presentationOwner = useRef(null); const cursorTimer = useRef(null); const requestTimer = useRef(null); const collaborationEnabledRef = useRef(true);
  const chatVisibleRef = useRef(false); const messagePulseTimer = useRef(null);
  const participantHandStates = useRef(new Map()); const participantSnapshotReady = useRef(false);
  const annotationStrokesRef = useRef([]);
  const musicStateRef = useRef({ trackId: null, playing: false, position: 0, startedAt: null, revision: 0, volume: .28, syncMode: 'snapshot' }); const musicTracksRef = useRef(MEETING_MUSIC_TRACKS); const musicBroadcastTimer = useRef(null); const pendingMusicBroadcast = useRef(null); const lastMusicBroadcastAt = useRef(0);
  const queryCode = new URLSearchParams(location.search).get('meeting')?.toUpperCase() || '';
  const [meetings, setMeetings] = useState([]); const [meeting, setMeeting] = useState(null); const [waiting, setWaiting] = useState(false); const [waitingParticipants, setWaitingParticipants] = useState([]); const [busy, setBusy] = useState(false);
  const [media, setMedia] = useState(null); const [sharing, setSharing] = useState(null); const [cropSource, setCropSource] = useState(null); const [privacySource, setPrivacySource] = useState(null); const [savedCrop, setSavedCrop] = useState(() => { try { return JSON.parse(localStorage.getItem(cropKey) || 'null'); } catch { return null; } }); const [savedMasks, setSavedMasks] = useState(() => { try { return JSON.parse(localStorage.getItem(maskKey) || 'null'); } catch { return null; } });
  const [mic, setMic] = useState(false); const [camera, setCamera] = useState(false); const [joined, setJoined] = useState(false); const [status, setStatus] = useState('offline'); const [relayReady, setRelayReady] = useState(null);
  const [participants, setParticipants] = useState([]); const [remoteStreams, setRemoteStreams] = useState({}); const [peerStates, setPeerStates] = useState({});
  const [handRaised, setHandRaised] = useState(false); const [reactionMenu, setReactionMenu] = useState(false); const [reactions, setReactions] = useState([]); const [shareMenu, setShareMenu] = useState(false); const [localSpeaking, setLocalSpeaking] = useState(false);
  const [sideTab, setSideTab] = useState('people'); const [mobilePanelOpen, setMobilePanelOpen] = useState(false); const [messages, setMessages] = useState([]); const [floatingMessages, setFloatingMessages] = useState([]); const [unreadMessages, setUnreadMessages] = useState(0); const [messagePulse, setMessagePulse] = useState(false); const [replyTo, setReplyTo] = useState(null); const [inviteOpen, setInviteOpen] = useState(false); const [guestLinkOpen, setGuestLinkOpen] = useState(false); const [guestLink, setGuestLink] = useState(null); const [members, setMembers] = useState([]); const [onlineUserIds, setOnlineUserIds] = useState(() => new Set());
  const [pipActive, setPipActive] = useState(false);
  const [musicOpen, setMusicOpen] = useState(false); const [musicState, setMusicState] = useState(musicStateRef.current); const [musicTracks, setMusicTracks] = useState(MEETING_MUSIC_TRACKS); const [musicUploading, setMusicUploading] = useState(false);
  const [audioBlocked, setAudioBlocked] = useState(false); const [shareHasAudio, setShareHasAudio] = useState(false); const [shareAudioEnabled, setShareAudioEnabled] = useState(true); const [participantMicsLocked, setParticipantMicsLocked] = useState(false); const [collaborationEnabled, setCollaborationEnabled] = useState(true); const [collaborationMode, setCollaborationMode] = useState(null); const [collaborationColor, setCollaborationColor] = useState('#ffcf5a'); const [annotationTool, setAnnotationTool] = useState('pen'); const [analysisToolsOpen, setAnalysisToolsOpen] = useState(false);
  const [collaborationRequest, setCollaborationRequest] = useState(null); const [requestedCollaboration, setRequestedCollaboration] = useState(null); const [collaborationPermission, setCollaborationPermission] = useState(null);
  const [annotationStrokes, setAnnotationStrokes] = useState([]); const [selectedAnnotationId, setSelectedAnnotationId] = useState(null); const [remoteCursors, setRemoteCursors] = useState({}); const [confirmation, setConfirmation] = useState(null);

  const loadMeetingMusicTracks = useCallback(async () => {
    const uploaded = await api.getMeetingMusicTracks(); const next = [...MEETING_MUSIC_TRACKS, ...uploaded.filter((track) => !MEETING_MUSIC_TRACKS.some((item) => item.id === track.id))];
    musicTracksRef.current = next; setMusicTracks(next); return next;
  }, []);

  useEffect(() => () => stopAllMeetingReactionSounds(), []);
  useEffect(() => () => clearTimeout(musicBroadcastTimer.current), []);
  useEffect(() => { annotationStrokesRef.current = annotationStrokes; }, [annotationStrokes]);
  useEffect(() => {
    const query = window.matchMedia('(max-width: 1000px)');
    const sync = () => {
      const visible = sideTab === 'chat' && (!query.matches || mobilePanelOpen); chatVisibleRef.current = visible;
      if (visible) { setUnreadMessages(0); setFloatingMessages([]); }
    };
    sync(); query.addEventListener?.('change', sync); return () => query.removeEventListener?.('change', sync);
  }, [sideTab, mobilePanelOpen]);
  useEffect(() => {
    if (!joined) return undefined;
    let reactionImages = []; let lightning = null; let disposed = false;
    const preloadReactions = async () => {
      for (const source of [MONEY_ROCKET_ASSET, MONEY_CHARACTER_ASSET, MONEY_ALIEN_ASSET, GALACTIC_ARMOR_STAGE_ONE, GALACTIC_ARMOR_BLUEPRINT, GALACTIC_ARMOR_ACTION, GALACTIC_ARMOR_FINAL, PHOENIX_BASE_ASSET, PHOENIX_SUPER_ASSET, MCLAREN_PROFIT_ASSET, GALAXY_DANCER_ASSET, GALAXY_DANCER_ICON]) {
        if (disposed) return;
        const image = new Image(); image.decoding = 'async'; image.src = source; reactionImages.push(image); await image.decode?.().catch(() => {});
      }
      if (disposed) return;
      lightning = document.createElement('video'); lightning.preload = 'auto'; lightning.src = PHOENIX_LIGHTNING_ASSET; lightning.load();
    };
    const idle = typeof requestIdleCallback === 'function' ? requestIdleCallback(preloadReactions, { timeout: 800 }) : setTimeout(preloadReactions, 0);
    return () => { disposed = true; if (typeof cancelIdleCallback === 'function') cancelIdleCallback(idle); else clearTimeout(idle); reactionImages.forEach((image) => image.removeAttribute('src')); lightning?.pause(); lightning?.removeAttribute('src'); lightning?.load(); };
  }, [joined]);

  const rememberMeeting = (value) => { localStorage.setItem(activeKey, JSON.stringify({ roomCode: value.roomCode, title: value.title, role: value.role || (value.host ? 'HOST' : 'PARTICIPANT') })); };
  const forgetMeeting = () => { localStorage.removeItem(activeKey); };
  const readMediaPreferences = () => { try { return JSON.parse(localStorage.getItem(mediaKey) || '{}'); } catch { return {}; } };
  const saveMediaPreferences = (changes) => { const current = readMediaPreferences(); localStorage.setItem(mediaKey, JSON.stringify({ mic: Boolean(current.mic), camera: Boolean(current.camera), sharing: Boolean(current.sharing), ...changes })); };
  const restoreMediaPreferences = async () => {
    const preferences = readMediaPreferences(); let restoredMic = false; let restoredCamera = false;
    if ((preferences.mic || preferences.camera) && navigator.mediaDevices?.getUserMedia) {
      try {
        const captured = await navigator.mediaDevices.getUserMedia({ audio: preferences.mic ? voiceCaptureConstraints() : false, video: Boolean(preferences.camera) });
        const restored = preferences.mic ? await createLongRangeMicrophoneStream(captured) : captured;
        stopMeetingStream(mediaRef.current); mediaRef.current = restored; setMedia(restored);
        restoredMic = restored.getAudioTracks().some((track) => track.readyState === 'live'); restoredCamera = restored.getVideoTracks().some((track) => track.readyState === 'live');
        setMic(restoredMic); setCamera(restoredCamera);
      } catch { toast('La reunión se reanudó. El navegador requiere que vuelvas a activar cámara o micrófono manualmente.', 'info'); }
    }
    if (preferences.sharing) { saveMediaPreferences({ sharing: false }); toast('La reunión se reanudó. Por seguridad del navegador, debes autorizar nuevamente la pantalla compartida.', 'info'); }
    return { mic: restoredMic, camera: restoredCamera };
  };
  const mergeMessage = useCallback((message) => setMessages((items) => items.some((item) => item.id === message.id) ? items.map((item) => item.id === message.id ? { ...item, ...message } : item) : [...items, message]), []);
  const applyChatReaction = useCallback((update) => { if (!update.emoji) return; setMessages((items) => items.map((item) => { if (item.id !== update.messageId) return item; const reactions = [...(item.reactions || [])]; const index = reactions.findIndex((entry) => entry.emoji === update.emoji); if (index < 0 && update.active) reactions.push({ emoji: update.emoji, count: 1, mine: update.userId === user.id }); else if (index >= 0) { const current = reactions[index]; const count = Math.max(0, current.count + (update.active ? 1 : -1)); if (!count) reactions.splice(index, 1); else reactions[index] = { ...current, count, ...(update.userId === user.id ? { mine: update.active } : {}) }; } return { ...item, reactions }; })); }, [user.id]);
  const showFloatingMessage = (message) => {
    if (!message?.body || message.senderId === user.id || chatVisibleRef.current) return;
    const id = crypto.randomUUID(); const notice = { id, senderId: message.senderId, senderName: String(message.senderName || 'Participante').slice(0, 100), senderAvatar: message.senderAvatar, senderMembership: message.senderMembership, body: String(message.body).slice(0, 240) };
    setFloatingMessages((items) => [...items.slice(-3), notice]); setUnreadMessages((count) => Math.min(99, count + 1)); setMessagePulse(false); requestAnimationFrame(() => setMessagePulse(true));
    clearTimeout(messagePulseTimer.current); messagePulseTimer.current = setTimeout(() => setMessagePulse(false), 700);
    if (navigator.vibrate && document.visibilityState === 'visible') navigator.vibrate(32);
    setTimeout(() => setFloatingMessages((items) => items.filter((item) => item.id !== id)), 5200);
  };
  const showReaction = ({ emoji, peerId, senderName }) => { if (![...EMOJIS, ...COSMIC_REACTIONS.map((item) => item.id)].includes(emoji)) return; const id = crypto.randomUUID(); const name = String(senderName || connection.current?.participants.get(peerId)?.name || 'Participante').slice(0, 100); const soundManaged = emoji === PHOENIX_TRANSFORM_REACTION || emoji === 'ALIEN_BIRTHDAY'; setReactions((items) => [...items, { id, emoji, senderName: name, soundManaged }]); if (soundManaged) playMeetingReactionSound(emoji, id).then((played) => { if (!played) { stopMeetingReactionSound(id); setReactions((items) => items.map((item) => item.id === id ? { ...item, soundManaged: false } : item)); } }).catch(() => { stopMeetingReactionSound(id); setReactions((items) => items.map((item) => item.id === id ? { ...item, soundManaged: false } : item)); }); const cosmic = COSMIC_REACTIONS.some((item) => item.id === emoji); const lifetime = emoji === PHOENIX_TRANSFORM_REACTION ? 11_300 : emoji === GALACTIC_TAKE_PROFIT_REACTION ? 7_400 : emoji === 'UFO' ? 8_300 : emoji === 'ALIEN_BIRTHDAY' ? 6_300 : cosmic ? 4200 : 2400; setTimeout(() => { stopMeetingReactionSound(id); setReactions((items) => items.filter((item) => item.id !== id)); }, lifetime); };
  const applyMeetingMusicState = (next) => { musicStateRef.current = next; setMusicState(next); };
  const receiveMeetingMusicState = async (next) => {
    let tracks = musicTracksRef.current;
    if (!tracks.some((track) => track.id === next.trackId)) tracks = await loadMeetingMusicTracks().catch(() => tracks);
    if (!tracks.some((track) => track.id === next.trackId) || next.revision <= musicStateRef.current.revision) return;
    applyMeetingMusicState({ ...next, startedAt: next.playing ? Date.now() : null });
  };
  const receiveMeetingMusicVolume = ({ volume, revision }) => {
    const current = musicStateRef.current;
    if (!current.trackId || !Number.isFinite(volume) || revision < current.revision) return;
    applyMeetingMusicState({ ...current, volume: Math.max(0, Math.min(1, volume)), revision: Math.max(current.revision, revision), syncMode: 'volume' });
  };
  const sendCurrentMeetingMusicState = (target = null) => {
    const current = musicStateRef.current; if (!current.trackId) return;
    const now = Date.now();
    connection.current?.publishMeetingMusicState({ ...current, position: meetingMusicPosition(current), startedAt: current.playing ? now : null, revision: Math.max(now, current.revision + 1), syncMode: 'snapshot' }, target);
  };
  const publishMeetingMusicControl = (next, immediate = false) => {
    pendingMusicBroadcast.current = next;
    const send = () => { musicBroadcastTimer.current = null; const value = pendingMusicBroadcast.current; pendingMusicBroadcast.current = null; if (!value) return; lastMusicBroadcastAt.current = Date.now(); connection.current?.publishMeetingMusicState(value); if (value.syncMode === 'volume') connection.current?.publishMeetingMusicVolume(value.volume, value.revision); };
    if (immediate) { clearTimeout(musicBroadcastTimer.current); send(); return; }
    if (!musicBroadcastTimer.current) musicBroadcastTimer.current = setTimeout(send, Math.max(0, 60 - (Date.now() - lastMusicBroadcastAt.current)));
  };
  const controlMeetingMusic = (command) => {
    if (meeting?.role !== 'HOST' || String(user.email || '').trim().toLowerCase() !== MEETING_MUSIC_CONTROLLER_EMAIL) return;
    const tracks = musicTracksRef.current; const current = musicStateRef.current;
    if (!tracks.length) { if (command.type !== 'volume') toast('La lista estará disponible cuando agregues las canciones.', 'info'); return; }
    const activeIndex = Math.max(0, tracks.findIndex((track) => track.id === current.trackId)); const now = Date.now();
    let trackId = current.trackId || tracks[0].id; let position = meetingMusicPosition(current); let playing = current.playing; let volume = current.volume;
    if (command.type === 'select') { trackId = command.trackId; position = 0; playing = true; setMusicOpen(false); }
    if (command.type === 'toggle') { if (!current.trackId) position = 0; playing = !current.playing; }
    if (command.type === 'next') { trackId = tracks[(activeIndex + 1) % tracks.length].id; position = 0; playing = true; }
    if (command.type === 'previous') { if (position > 3) position = 0; else { trackId = tracks[(activeIndex - 1 + tracks.length) % tracks.length].id; position = 0; } playing = true; }
    if (command.type === 'seek') position = Math.max(0, command.position || 0);
    if (command.type === 'volume') volume = Math.max(0, Math.min(1, command.volume));
    const syncMode = ['select', 'seek', 'next', 'previous'].includes(command.type) ? 'transport' : command.type === 'volume' ? 'volume' : 'transport';
    const next = { trackId, position, playing, volume, startedAt: playing ? now : null, revision: Math.max(now, current.revision + 1), syncMode };
    applyMeetingMusicState(next);
    publishMeetingMusicControl(next, !['volume', 'seek'].includes(command.type));
  };
  const uploadMeetingMusic = async (file) => {
    setMusicUploading(true);
    try {
      const track = await api.uploadMeetingMusic(file); const next = [...musicTracksRef.current.filter((item) => item.id !== track.id), track];
      musicTracksRef.current = next; setMusicTracks(next); toast(`“${track.title}” quedó lista para reproducir.`);
    } catch (error) { toast(error.message, 'error'); } finally { setMusicUploading(false); }
  };
  const enforceParticipantMicLock = (locked, role, by = '', notify = false) => {
    const active = Boolean(locked); setParticipantMicsLocked(active);
    if (role !== 'HOST' && active) { const track = mediaRef.current.getAudioTracks()[0]; setMeetingTrackEnabled(track, false); setMic(false); setLocalSpeaking(false); saveMediaPreferences({ mic: false }); connection.current?.setPresence({ mic: false, speaking: false }); }
    if (notify && role !== 'HOST') toast(active ? `${by || 'El anfitrión'} silenció y bloqueó los micrófonos.` : `${by || 'El anfitrión'} permitió activar los micrófonos.`, 'info');
  };
  const resetCollaboration = () => { collaborationGrants.current.clear(); collaborationRequestTimes.current.clear(); clearTimeout(requestTimer.current); setCollaborationMode(null); setAnnotationTool('pen'); setAnalysisToolsOpen(false); setCollaborationRequest(null); setRequestedCollaboration(null); setCollaborationPermission(null); setAnnotationStrokes([]); setSelectedAnnotationId(null); setRemoteCursors({}); };
  const enforceCollaborationAccess = (enabled, by = '', notify = false) => {
    const active = enabled !== false; collaborationEnabledRef.current = active; setCollaborationEnabled(active);
    if (!active) resetCollaboration();
    if (notify) toast(active ? `${by || 'El administrador'} habilitó las herramientas de colaboración.` : `${by || 'El administrador'} pausó las herramientas de colaboración.`, 'info');
  };
  const mergeAnnotationPoint = (message) => {
    const { strokeId, point, start, color, tool = 'pen' } = message; if (!/^[0-9a-f-]{16,64}$/i.test(strokeId || '') || !point || !Number.isFinite(point.x) || !Number.isFinite(point.y) || point.x < 0 || point.x > 1000 || point.y < 0 || point.y > 1000) return;
    const safeColor = /^#[0-9a-f]{6}$/i.test(color || '') ? color : '#ffcf5a';
    setAnnotationStrokes((items) => {
      const index = items.findIndex((item) => item.id === strokeId);
      if (index < 0) return [...items.slice(-199), { id: strokeId, tool, color: safeColor, width: 2.5, points: [point] }];
      const next = [...items]; const current = next[index]; const points = start ? [point] : tool === 'pen' ? [...current.points.slice(-1999), point] : [current.points[0], point]; next[index] = { ...current, tool, points }; return next;
    });
  };
  const handleCollaboration = (message) => {
    const client = connection.current; if (!client || !message?.source) return;
    if (message.type === 'collab-state-request') {
      if (!sharingRef.current || message.target !== client.selfId || message.presenterPeerId !== client.selfId) return;
      client.collaborate('collab-state', { presenterPeerId: client.selfId, strokes: sanitizeAnnotationStrokes(annotationStrokesRef.current) }, message.source); return;
    }
    if (message.type === 'collab-state') {
      const owner = presentationOwner.current;
      if (!owner || message.target !== client.selfId || message.source !== owner || message.presenterPeerId !== owner) return;
      setAnnotationStrokes(sanitizeAnnotationStrokes(message.strokes)); return;
    }
    if (message.type === 'collab-request') {
      if (!collaborationEnabledRef.current) return;
      if (!sharingRef.current || message.target !== client.selfId || !['draw', 'pointer'].includes(message.mode)) return;
      const peer = client.participants.get(message.source); if (!peer) return;
      const lastRequest = collaborationRequestTimes.current.get(message.source) || 0; if (Date.now() - lastRequest < 5000) return;
      collaborationRequestTimes.current.set(message.source, Date.now());
      setCollaborationRequest({ requestId: message.requestId, peerId: message.source, mode: message.mode, name: peer.name || 'Un participante' }); return;
    }
    if (message.type === 'collab-grant') {
      if (message.presenterPeerId !== presentationOwner.current || message.source !== message.presenterPeerId || !['draw', 'pointer'].includes(message.mode)) return;
      if (message.approved) collaborationGrants.current.set(message.grantee, message.mode); else collaborationGrants.current.delete(message.grantee);
      if (message.grantee === client.selfId) {
        clearTimeout(requestTimer.current); setRequestedCollaboration(null);
        if (message.approved) { setCollaborationPermission({ presenterPeerId: message.presenterPeerId, mode: message.mode }); setCollaborationMode(message.mode); toast(message.mode === 'draw' ? 'Puedes dibujar sobre la presentación.' : 'Control guiado activado: usa el puntero para orientar al presentador.'); }
        else { setCollaborationPermission(null); setCollaborationMode(null); toast('El presentador no concedió el permiso.', 'info'); }
      }
      return;
    }
    const owner = presentationOwner.current;
    if (!owner || message.presenterPeerId !== owner) return;
    if (['collab-clear', 'collab-reset'].includes(message.type)) {
      if (message.source !== owner) return;
      if (message.type === 'collab-clear') setAnnotationStrokes([]); else resetCollaboration();
      return;
    }
    const authorized = message.source === owner || collaborationGrants.current.get(message.source) === message.mode;
    if (!authorized) return;
    if (message.type === 'collab-point' && message.mode === 'draw') mergeAnnotationPoint(message);
    if (message.type === 'collab-update' && message.mode === 'draw') {
      const stroke = sanitizeAnnotationStrokes([message.stroke])[0]; if (stroke) setAnnotationStrokes((items) => items.map((item) => item.id === stroke.id ? stroke : item));
    }
    if (message.type === 'collab-delete' && message.mode === 'draw' && /^[0-9a-f-]{16,64}$/i.test(message.strokeId || '')) setAnnotationStrokes((items) => items.filter((item) => item.id !== message.strokeId));
    if (message.type === 'collab-point' && message.mode === 'pointer') {
      if (!message.point || !Number.isFinite(message.point.x) || !Number.isFinite(message.point.y) || message.point.x < 0 || message.point.x > 1000 || message.point.y < 0 || message.point.y > 1000) return;
      const peer = client.participants.get(message.source);
      const color = /^#[0-9a-f]{6}$/i.test(message.color || '') ? message.color : '#b98cff';
      setRemoteCursors((items) => ({ ...items, [message.source]: { ...message.point, color, name: peer?.name } }));
      clearTimeout(cursorTimer.current); cursorTimer.current = setTimeout(() => setRemoteCursors({}), 1800);
    }
  };

  const stopMedia = () => { stopMeetingStream(mediaRef.current); mediaRef.current = new MediaStream(); setMedia(null); setMic(false); setCamera(false); };
  const disconnect = useCallback((clearMeeting = false) => { entrySequence.current += 1; connectSequence.current += 1; connection.current?.disconnect(); connection.current = null; if (document.pictureInPictureElement === pipVideoRef.current) document.exitPictureInPicture?.().catch(() => {}); if (pipVideoRef.current?.webkitPresentationMode === 'picture-in-picture') pipVideoRef.current.webkitSetPresentationMode('inline'); pipPlaceholderRef.current?.close(); pipPlaceholderRef.current = null; setPipActive(false); participantHandStates.current.clear(); participantSnapshotReady.current = false; setJoined(false); setWaiting(false); setParticipants([]); setRemoteStreams({}); setPeerStates({}); setStatus('offline'); setRelayReady(null); setHandRaised(false); setParticipantMicsLocked(false); setFloatingMessages([]); setUnreadMessages(0); setMobilePanelOpen(false); setConfirmation(null); setMusicOpen(false); applyMeetingMusicState({ trackId: null, playing: false, position: 0, startedAt: null, revision: 0, volume: .28, syncMode: 'snapshot' }); resetCollaboration(); if (clearMeeting) { setMeeting(null); setMessages([]); forgetMeeting(); } }, []);
  useEffect(() => {
    const epoch = ++lifecycleEpoch.current;
    return () => { if (lifecycleEpoch.current === epoch) lifecycleEpoch.current += 1; entrySequence.current += 1; connectSequence.current += 1; connection.current?.disconnect(); connection.current = null; sharedAudio.current?.close(); pipPlaceholderRef.current?.close(); pipPlaceholderRef.current = null; if (document.pictureInPictureElement === pipVideoRef.current) document.exitPictureInPicture?.().catch(() => {}); stopMeetingStream(mediaRef.current); sourceStream.current?.getTracks().forEach((track) => track.stop()); sharingRef.current?.getTracks().forEach((track) => track.stop()); stopMeetingVideoRender(renderLoop); clearTimeout(cursorTimer.current); clearTimeout(requestTimer.current); clearTimeout(messagePulseTimer.current); };
  }, []);
  useLayoutEffect(() => { setPwaMeetingState({ busy, joined, waiting }); onSessionChange?.({ active: joined || waiting, busy, joined, waiting, title: meeting?.title || '', roomCode: meeting?.roomCode || '', mic, camera, sharing: Boolean(sharing), audioBlocked }); }, [busy, joined, waiting, meeting?.title, meeting?.roomCode, mic, camera, sharing, audioBlocked, onSessionChange]);
  useEffect(() => {
    if (user.isGuest) return undefined;
    const unsubscribe = onOnlineUsersChange((userIds) => setOnlineUserIds(userIds));
    primeRealtime(user.id).catch(() => {});
    return () => { unsubscribe(); releaseRealtimePrime(user.id); };
  }, [user.id, user.isGuest]);
  useEffect(() => { api.getMyMeetings().then(setMeetings).catch((error) => toast(error.message, 'error')); }, []);

  const connectAccess = async (access, expectedEpoch = lifecycleEpoch.current, { restoreMedia = false } = {}) => {
    if (expectedEpoch !== lifecycleEpoch.current) return false;
    const sequence = ++connectSequence.current;
    const legacyParticipantStatus = ['ADMITTED', 'WAITING', 'INVITED', 'DENIED'].includes(access.status) ? access.status : null;
    const normalized = { ...access, role: access.role || (access.host ? 'HOST' : 'PARTICIPANT'), participantStatus: access.participantStatus || legacyParticipantStatus || (access.host ? 'ADMITTED' : null) };
    setMeeting(normalized); setMessages(normalized.messages || []); setUnreadMessages(0); setFloatingMessages([]); setParticipantMicsLocked(Boolean(normalized.participantMicsLocked)); collaborationEnabledRef.current = normalized.collaborationEnabled !== false; setCollaborationEnabled(normalized.collaborationEnabled !== false); rememberMeeting(normalized);
    if (normalized.participantStatus !== 'ADMITTED') { resumeMediaRequested.current = resumeMediaRequested.current || restoreMedia; setWaiting(true); setStatus('waiting'); return true; }
    let activeMedia = { mic, camera };
    if (restoreMedia || resumeMediaRequested.current) { activeMedia = await restoreMediaPreferences(); resumeMediaRequested.current = false; }
    if (normalized.role !== 'HOST' && normalized.participantMicsLocked) { const track = mediaRef.current.getAudioTracks()[0]; setMeetingTrackEnabled(track, false); activeMedia.mic = false; setMic(false); saveMediaPreferences({ mic: false }); }
    setWaiting(false); setJoined(true); setStatus('signaling'); connection.current?.disconnect(); participantHandStates.current.clear(); participantSnapshotReady.current = false;
    const isCurrent = (client) => expectedEpoch === lifecycleEpoch.current && sequence === connectSequence.current && connection.current === client;
    let client;
    client = new SupabaseMeetingConnection({
      onStatus: (value) => { if (isCurrent(client)) setStatus(value); }, onParticipants: (value) => {
        if (!isCurrent(client)) return;
        if (participantSnapshotReady.current) for (const peer of value) {
          if (peer.handRaised && participantHandStates.current.get(peer.peerId) === false) announceRaisedHand(peer.name);
        }
        participantHandStates.current = new Map(value.map((peer) => [peer.peerId, Boolean(peer.handRaised)])); participantSnapshotReady.current = true; setParticipants(value);
      },
      onRemoteStream: (peerId, stream) => { if (isCurrent(client)) setRemoteStreams((current) => { const next = { ...current }; if (stream) next[peerId] = stream; else delete next[peerId]; return next; }); },
      onParticipantLeft: (participant) => { if (isCurrent(client)) toast(`${participant.name || 'Un participante'} dejó la sala.`, 'info'); },
      onPeerState: (peerId, state) => { if (isCurrent(client)) setPeerStates((current) => ({ ...current, [peerId]: state })); }, onReaction: (value) => { if (isCurrent(client)) showReaction(value); }, onChat: (value, options) => { if (isCurrent(client)) { mergeMessage(value); if (options?.announce !== false) showFloatingMessage(value); } },
      onChatHistory: (history) => { if (isCurrent(client)) history.forEach(mergeMessage); }, onChatReaction: (value) => { if (isCurrent(client)) applyChatReaction(value); },
      onMeetingMusicState: (value) => { if (isCurrent(client)) receiveMeetingMusicState(value); },
      onMeetingMusicVolume: (value) => { if (isCurrent(client)) receiveMeetingMusicVolume(value); },
      onMeetingMusicRequest: (peerId) => { if (isCurrent(client)) sendCurrentMeetingMusicState(peerId); },
      onCollaboration: (value) => { if (isCurrent(client)) handleCollaboration(value); },
      onCollaborationAccess: ({ enabled, by }) => { if (isCurrent(client)) enforceCollaborationAccess(enabled, by, true); },
      onForceMute: ({ by }) => { if (!isCurrent(client)) return; const track = mediaRef.current.getAudioTracks()[0]; setMeetingTrackEnabled(track, false); setMic(false); saveMediaPreferences({ mic: false }); client.setPresence({ mic: false, speaking: false }); toast(`${by || 'El anfitrión'} silenció tu micrófono.`, 'info'); },
      onParticipantMicsLock: ({ locked, by }) => { if (isCurrent(client)) enforceParticipantMicLock(locked, normalized.role, by, true); },
      onMeetingEnded: async ({ by }) => { if (!isCurrent(client)) return; await stopShare(); saveMediaPreferences({ mic: false, camera: false, sharing: false }); disconnect(true); stopMedia(); api.getMyMeetings().then(setMeetings).catch(() => {}); toast(`${by || 'El anfitrión'} finalizó la reunión.`, 'info'); },
    });
    client.setPresence({ mic: activeMedia.mic, camera: activeMedia.camera, sharing: false, handRaised, speaking: false }); connection.current = client;
    try {
      let iceServers = normalized.iceServers; let relayInfo = null;
      try {
        const relay = await api.getTurnCredentials(normalized.meetingId);
        relayInfo = relay;
        if (relay?.iceServers?.length) iceServers = relay.iceServers;
        setRelayReady(Boolean(relay?.relayReady));
      } catch { setRelayReady(false); }
      const usingTurn = iceServers?.some((server) => server.username && server.credential);
      await client.connect({ roomId: normalized.meetingId, role: normalized.role, hostId: normalized.hostId, stream: reliableMeetingStream(mediaRef.current), iceServers, user });
      if (!isCurrent(client)) { client.disconnect(); return false; }
      if (usingTurn) client.scheduleIceRefresh(relayInfo?.expiresIn);
      await loadMeetingMusicTracks().catch(() => musicTracksRef.current);
      if (normalized.role !== 'HOST') client.requestMeetingMusicState();
      toast(`Conectado a ${normalized.title}${usingTurn ? ' con relay TURN.' : '; TURN aún no está configurado.'}`, usingTurn ? undefined : 'info');
      return true;
    } catch (error) { client.disconnect(); if (!isCurrent(client) || error.name === 'AbortError') return false; connection.current = null; setJoined(false); throw error; }
  };

  const enterMeeting = ({ roomCode, password = '', restoreMedia = false }) => {
    primeMeetingAudio();
    const epoch = lifecycleEpoch.current; const key = `${epoch}:${String(roomCode).toUpperCase()}:${password}`;
    if (entryInFlight.current?.key === key) return entryInFlight.current.promise;
    resumeMediaRequested.current = resumeMediaRequested.current || restoreMedia;
    const requestId = ++entrySequence.current;
    const promise = (async () => { setBusy(true); try { const access = await getMeetingAccess({ roomCode, password }); if (epoch !== lifecycleEpoch.current || requestId !== entrySequence.current) return false; return await connectAccess(access, epoch, { restoreMedia }); } catch (error) { if (epoch === lifecycleEpoch.current && requestId === entrySequence.current) { disconnect(!restoreMedia); toast(error.message, 'error'); } return false; } finally { const ownsEntry = entryInFlight.current?.promise === promise; if (ownsEntry) entryInFlight.current = null; if (ownsEntry && epoch === lifecycleEpoch.current) setBusy(false); } })();
    entryInFlight.current = { key, promise }; return promise;
  };
  useEffect(() => { const epoch = lifecycleEpoch.current; if (resumed.current === epoch) return; resumed.current = epoch; if (joinRequest?.roomCode) return; try { const saved = JSON.parse(localStorage.getItem(activeKey) || 'null'); if (saved?.roomCode) enterMeeting({ roomCode: saved.roomCode, restoreMedia: true }); } catch { forgetMeeting(); } }, []);
  useEffect(() => {
    const epoch = lifecycleEpoch.current; if (!joinRequest?.roomCode || (handledJoinRequest.current?.id === joinRequest.id && handledJoinRequest.current?.epoch === epoch)) return;
    handledJoinRequest.current = { id: joinRequest.id, epoch }; enterMeeting({ roomCode: joinRequest.roomCode });
  }, [joinRequest?.id, joinRequest?.roomCode]);

  useEffect(() => {
    if (!waiting || !meeting?.roomCode || !meeting?.meetingId) return undefined;
    let connecting = false;
    const refresh = async () => { if (connecting) return; connecting = true; try { const access = await getMeetingAccess({ roomCode: meeting.roomCode }); if ((access.participantStatus || access.status) === 'ADMITTED') await connectAccess(access); } catch (error) { if (/no autorizó|terminó/.test(error.message)) { disconnect(true); toast(error.message, 'error'); } } finally { connecting = false; } };
    const unsubscribe = api.onMeetingParticipantChange(meeting.meetingId, refresh); const timer = setInterval(refresh, 5_000);
    return () => { unsubscribe(); clearInterval(timer); };
  }, [waiting, meeting?.roomCode, meeting?.meetingId]);
  useEffect(() => {
    if (!joined || !meeting?.meetingId) return undefined;
    const refresh = async () => { try { const state = await api.getMeetingState({ meetingId: meeting.meetingId }); if (meeting.role === 'HOST') setWaitingParticipants(state.waitingParticipants || []); setMeeting((current) => ({ ...current, locked: state.locked, participantMicsLocked: Boolean(state.participantMicsLocked), collaborationEnabled: state.collaborationEnabled !== false })); if (meeting.role !== 'HOST') enforceParticipantMicLock(state.participantMicsLocked, meeting.role); else setParticipantMicsLocked(Boolean(state.participantMicsLocked)); if (collaborationEnabledRef.current !== (state.collaborationEnabled !== false)) enforceCollaborationAccess(state.collaborationEnabled !== false); if (state.status === 'ENDED') disconnect(true); } catch {} };
    refresh(); const unsubscribe = api.onMeetingParticipantChange(meeting.meetingId, refresh); const timer = setInterval(refresh, 10_000);
    return () => { unsubscribe(); clearInterval(timer); };
  }, [joined, meeting?.meetingId, meeting?.role]);
  useEffect(() => {
    if (!joined || meeting?.role !== 'HOST' || !musicState.playing || !musicState.trackId) return undefined;
    const timer = setInterval(() => sendCurrentMeetingMusicState(), 4000);
    return () => clearInterval(timer);
  }, [joined, meeting?.role, musicState.playing, musicState.trackId]);
  useEffect(() => {
    if (!inviteOpen || meeting?.role !== 'HOST' || !meeting?.meetingId) return undefined;
    let active = true;
    const refresh = async () => { try { const candidates = await api.getMeetingInviteCandidates(meeting.meetingId); if (active) setMembers(candidates); } catch {} };
    const timer = setInterval(refresh, 3000); refresh();
    return () => { active = false; clearInterval(timer); };
  }, [inviteOpen, meeting?.meetingId, meeting?.role]);

  const createMeeting = async (form) => { primeMeetingAudio(); setBusy(true); try { const created = await api.createMeeting(form); setMeetings((items) => [created, ...items]); await connectAccess(created); } catch (error) { disconnect(true); toast(error.message, 'error'); } finally { setBusy(false); } };
  const sharedLocalStream = async (screen, microphone = mediaRef.current) => {
    sharedAudio.current?.close();
    const mixer = await createSharedAudioMixer(sourceStream.current, microphone); sharedAudio.current = mixer;
    mixer.setStateHandler?.((running) => {
      if (sharedAudio.current !== mixer || sharingRef.current !== screen || !connection.current) return;
      const reliableTrack = running && mixer.mixedTrack ? mixer.mixedTrack : mixer.fallbackTrack;
      connection.current.setLocalStream(new MediaStream([...(reliableTrack ? [reliableTrack] : []), ...screen.getVideoTracks()])).catch(() => {});
    });
    return new MediaStream([...(mixer.track ? [mixer.track] : []), ...screen.getVideoTracks()]);
  };
  const publishMedia = async (next) => { mediaRef.current = next; setMedia(next); await connection.current?.setLocalStream(sharingRef.current ? await sharedLocalStream(sharingRef.current, next) : reliableMeetingStream(next)); };
  const acquireTrack = async (kind) => { if (!navigator.mediaDevices?.getUserMedia) throw new Error('Tu navegador no ofrece captura de cámara y micrófono.'); const captured = await navigator.mediaDevices.getUserMedia({ audio: kind === 'audio' ? voiceCaptureConstraints() : false, video: kind === 'video' }); const prepared = kind === 'audio' ? await createLongRangeMicrophoneStream(captured) : captured; const track = prepared.getTracks()[0]; const replaced = mediaRef.current.getTracks().filter((item) => item.kind === kind); const retained = mediaRef.current.getTracks().filter((item) => item.kind !== kind); replaced.forEach(stopMeetingTrack); await publishMedia(new MediaStream([...retained, track])); return track; };
  const toggleTrack = async (kind) => { try { const isAudio = kind === 'audio'; if (isAudio && meeting?.role !== 'HOST' && participantMicsLocked) { toast('El anfitrión bloqueó temporalmente los micrófonos.', 'info'); return; } const active = isAudio ? mic : camera; let track = mediaRef.current.getTracks().find((item) => item.kind === kind && item.readyState === 'live'); if (!track) track = await acquireTrack(kind); else if (isAudio) setMeetingTrackEnabled(track, !active); else track.enabled = !active; const enabled = track.enabled; if (isAudio) setMic(enabled); else setCamera(enabled); saveMediaPreferences(isAudio ? { mic: enabled } : { camera: enabled }); connection.current?.setPresence({ mic: isAudio ? enabled : mic, camera: isAudio ? camera : enabled, sharing: Boolean(sharingRef.current), handRaised, speaking: isAudio ? localSpeaking && enabled : localSpeaking }); } catch (error) { toast(error.message || 'No fue posible acceder al dispositivo.', 'error'); } };
  const stopShare = async () => {
    const owner = connection.current?.selfId;
    if (sharingRef.current && owner) connection.current?.collaborate('collab-reset', { presenterPeerId: owner });
    sharedAudio.current?.close(); sharedAudio.current = null; sourceStream.current?.getTracks().forEach((track) => track.stop()); sharingRef.current?.getTracks().forEach((track) => track.stop()); stopMeetingVideoRender(renderLoop); sourceStream.current = null; sharingRef.current = null; presentationOwner.current = null; setSharing(null); setShareHasAudio(false); setShareAudioEnabled(true); setCropSource(null); setPrivacySource(null); saveMediaPreferences({ sharing: false }); resetCollaboration(); await connection.current?.setLocalStream(reliableMeetingStream(mediaRef.current)); connection.current?.setPresence({ sharing: false });
  };
  const publishShare = async (stream) => { sharingRef.current = stream; presentationOwner.current = connection.current?.selfId || null; resetCollaboration(); setSharing(stream); saveMediaPreferences({ sharing: true }); await connection.current?.setLocalStream(await sharedLocalStream(stream)); connection.current?.setPresence({ sharing: true }); primeMeetingAudio(); requestAnimationFrame(primeMeetingAudio); };
  const toggleSharedAudio = () => {
    const tracks = sourceStream.current?.getAudioTracks() || [];
    if (!tracks.length) { toast('La fuente compartida no entregó sonido al navegador.', 'info'); return; }
    const next = !shareAudioEnabled; tracks.forEach((track) => { track.enabled = next; }); setShareAudioEnabled(next);
    toast(next ? 'Sonido de la pantalla compartida activado.' : 'Sonido de la pantalla compartida silenciado.', 'info');
  };
  const capture = async (custom = false, protectedMode = false) => {
    setShareMenu(false); if (!joined) return;
    try {
      const profile = meetingVideoProfile();
      const qualityVideo = custom ? { frameRate: { ideal: profile.frameRate, max: profile.frameRate } } : true;
      const stream = await requestDisplayCapture({ video: qualityVideo, audio: { suppressLocalAudioPlayback: false }, selfBrowserSurface: 'exclude', preferCurrentTab: false, surfaceSwitching: 'include', systemAudio: 'include' });
      const displayTrack = stream.getVideoTracks()[0];
      if (displayTrack) try { displayTrack.contentHint = isDesktopMeetingDevice() ? 'detail' : 'motion'; } catch {}
      displayTrack?.applyConstraints({ width: { ideal: profile.width }, height: { ideal: profile.height }, frameRate: { ideal: profile.frameRate, max: profile.frameRate } }).catch(() => {});
      stream.getAudioTracks().forEach((track) => track.applyConstraints?.({ suppressLocalAudioPlayback: false }).catch(() => {}));
      sourceStream.current = stream; setShareHasAudio(stream.getAudioTracks().length > 0); setShareAudioEnabled(true); displayTrack?.addEventListener('ended', stopShare, { once: true });
      if (protectedMode && user.role === 'ADMIN') setPrivacySource(stream);
      else if (custom) setCropSource(stream); else { await publishShare(stream); toast(stream.getAudioTracks().length ? 'Pantalla, micrófono y audio disponible mezclados correctamente.' : 'Pantalla y micrófono compartidos. El audio interno depende de la fuente y del navegador.', 'info'); }
    } catch (error) { if (error.name === 'NotAllowedError') toast('El dispositivo no concedió el permiso para grabar la pantalla. Autorízalo en el selector del sistema e inténtalo nuevamente.', 'info'); else if (error.name !== 'AbortError') toast(error.message, 'error'); }
  };
  const handleShareClick = () => { if (sharing) { stopShare(); return; } setReactionMenu(false); if (matchMedia('(max-width: 1000px), (pointer: coarse)').matches) { capture(false); return; } setShareMenu((open) => !open); };
  const shareRearCamera = async () => {
    setShareMenu(false); if (!joined) return;
    try {
      if (!navigator.mediaDevices?.getUserMedia) throw new Error('Tu navegador no permite capturar la cámara.');
      const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' }, width: { ideal: 1280 }, height: { ideal: 720 } }, audio: false });
      sourceStream.current = stream; setShareHasAudio(false); setShareAudioEnabled(true); stream.getVideoTracks()[0]?.addEventListener('ended', stopShare, { once: true }); await publishShare(stream);
      toast('Cámara trasera compartida como presentación. Úsala para documentos, pizarras o una segunda pantalla.');
    } catch (error) { if (error.name !== 'NotAllowedError') toast(error.message || 'No fue posible abrir la cámara trasera.', 'error'); }
  };
  const confirmCrop = async (crop) => {
    try {
      localStorage.setItem(cropKey, JSON.stringify(crop)); setSavedCrop(crop);
      const video = document.createElement('video'); video.srcObject = cropSource; video.muted = true; video.playsInline = true;
      await video.play(); await waitForVideoMetadata(video);
      const canvas = document.createElement('canvas'); const ctx = canvas.getContext('2d', { alpha: false });
      if (!ctx || typeof canvas.captureStream !== 'function') throw new Error('Tu navegador no permite compartir un área procesada.');
      const profile = meetingVideoProfile();
      const draw = () => {
        const sx = video.videoWidth * crop.x / 100; const sy = video.videoHeight * crop.y / 100;
        const sw = video.videoWidth * crop.w / 100; const sh = video.videoHeight * crop.h / 100; const scale = Math.min(1, profile.width / sw, profile.height / sh);
        if (canvas.width !== Math.round(sw * scale) || canvas.height !== Math.round(sh * scale)) { canvas.width = Math.max(2, Math.round(sw * scale)); canvas.height = Math.max(2, Math.round(sh * scale)); }
        ctx.imageSmoothingEnabled = true; ctx.imageSmoothingQuality = profile.smoothing;
        ctx.drawImage(video, sx, sy, sw, sh, 0, 0, canvas.width, canvas.height);
      };
      stopMeetingVideoRender(renderLoop); renderLoop.current = startMeetingVideoRender(video, profile.frameRate, draw); const processed = canvas.captureStream(profile.frameRate); const detailTrack = processed.getVideoTracks()[0]; if (detailTrack) try { detailTrack.contentHint = isDesktopMeetingDevice() ? 'detail' : 'motion'; } catch {} setCropSource(null); await publishShare(processed); toast(sourceStream.current?.getAudioTracks().length ? 'Área y sonido compartidos por WebRTC.' : 'Área compartida sin sonido. El navegador no entregó audio de la fuente seleccionada.', 'info');
    } catch (error) { await stopShare(); toast(error.message || 'No fue posible compartir el área seleccionada.', 'error'); }
  };
  const confirmPrivacyMasks = async (masks) => {
    try {
      localStorage.setItem(maskKey, JSON.stringify(masks)); setSavedMasks(masks);
      const video = document.createElement('video'); video.srcObject = privacySource; video.muted = true; video.playsInline = true;
      await video.play(); await waitForVideoMetadata(video);
      const canvas = document.createElement('canvas'); const ctx = canvas.getContext('2d', { alpha: false });
      if (!ctx || typeof canvas.captureStream !== 'function') throw new Error('Tu navegador no permite aplicar la protección visual antes de compartir.');
      const draw = () => {
        const scale = Math.min(1, 1280 / video.videoWidth); const width = Math.max(2, Math.round(video.videoWidth * scale)); const height = Math.max(2, Math.round(video.videoHeight * scale));
        if (canvas.width !== width || canvas.height !== height) { canvas.width = width; canvas.height = height; }
        ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
        for (const mask of masks) {
          const x = canvas.width * mask.x / 100; const y = canvas.height * mask.y / 100; const w = canvas.width * mask.w / 100; const h = canvas.height * mask.h / 100;
          ctx.fillStyle = '#05040a'; ctx.fillRect(x, y, w, h); ctx.strokeStyle = '#7f52c8'; ctx.lineWidth = Math.max(2, canvas.width / 640); ctx.strokeRect(x, y, w, h);
        }
      };
      stopMeetingVideoRender(renderLoop); renderLoop.current = startMeetingVideoRender(video, 24, draw); const protectedStream = canvas.captureStream(24); setPrivacySource(null); await publishShare(protectedStream);
      toast('Pantalla compartida con las zonas privadas integradas en el video.', 'info');
    } catch (error) { await stopShare(); toast(error.message || 'No fue posible aplicar la protección visual.', 'error'); }
  };
  const toggleHand = () => { const next = !handRaised; setHandRaised(next); if (next) announceRaisedHand(user.name); connection.current?.setPresence({ mic, camera, sharing: Boolean(sharingRef.current), handRaised: next, speaking: localSpeaking }); };
  const react = (emoji) => { connection.current?.react(emoji); showReaction({ emoji, senderName: user.name }); setReactionMenu(false); };
  const requestCollaboration = (mode, presenterPeerId) => {
    if (!collaborationEnabledRef.current || !presenterPeerId || requestedCollaboration) return;
    const requestId = crypto.randomUUID(); setRequestedCollaboration({ requestId, mode, presenterPeerId });
    connection.current?.collaborate('collab-request', { requestId, mode }, presenterPeerId);
    clearTimeout(requestTimer.current); requestTimer.current = setTimeout(() => setRequestedCollaboration((current) => current?.requestId === requestId ? null : current), 20000);
    toast(mode === 'draw' ? 'Solicitud de dibujo enviada al presentador.' : 'Solicitud de control guiado enviada al presentador.', 'info');
  };
  const respondCollaboration = (approved) => {
    const request = collaborationRequest; const client = connection.current; if (!request || !client?.selfId) return;
    if (!collaborationEnabledRef.current) approved = false;
    if (approved) collaborationGrants.current.set(request.peerId, request.mode); else collaborationGrants.current.delete(request.peerId);
    client.collaborate('collab-grant', { requestId: request.requestId, grantee: request.peerId, presenterPeerId: client.selfId, mode: request.mode, approved });
    setCollaborationRequest(null); toast(approved ? `Permiso concedido a ${request.name}.` : `Solicitud de ${request.name} rechazada.`, 'info');
  };
  const selectCollaborationMode = (mode, presenterPeerId) => {
    if (!collaborationEnabledRef.current) return;
    if (sharing) { setCollaborationMode((current) => current === mode ? null : mode); return; }
    if (collaborationPermission?.presenterPeerId === presenterPeerId && collaborationPermission.mode === mode) { setCollaborationMode((current) => current === mode ? null : mode); return; }
    requestCollaboration(mode, presenterPeerId);
  };
  const sendCollaborationPoint = (payload) => {
    const owner = presentationOwner.current; if (!owner || !collaborationEnabledRef.current) return;
    const message = { ...payload, presenterPeerId: owner };
    if (payload.mode === 'draw') mergeAnnotationPoint(message);
    else setRemoteCursors((items) => ({ ...items, [connection.current.selfId]: { ...payload.point, color: collaborationColor, name: user.name } }));
    connection.current?.collaborate('collab-point', message);
  };
  const chooseAnalysisTool = (tool) => { setAnnotationTool(tool); setCollaborationMode('draw'); setAnalysisToolsOpen(false); };
  const updateAnnotation = (stroke) => {
    const owner = presentationOwner.current; const safe = sanitizeAnnotationStrokes([stroke])[0]; if (!owner || !safe || !sharing) return;
    setSelectedAnnotationId(safe.id); setCollaborationColor(safe.color); setAnnotationStrokes((items) => items.map((item) => item.id === safe.id ? safe : item));
    connection.current?.collaborate('collab-update', { presenterPeerId: owner, mode: 'draw', stroke: safe });
  };
  const deleteAnnotation = (strokeId) => {
    const owner = presentationOwner.current; if (!owner || !sharing || !/^[0-9a-f-]{16,64}$/i.test(strokeId || '')) return;
    setAnnotationStrokes((items) => items.filter((item) => item.id !== strokeId)); setSelectedAnnotationId(null);
    connection.current?.collaborate('collab-delete', { presenterPeerId: owner, mode: 'draw', strokeId });
  };
  const changeAnnotationColor = (nextColor) => { setCollaborationColor(nextColor); const selected = annotationStrokesRef.current.find((stroke) => stroke.id === selectedAnnotationId); if (selected) updateAnnotation({ ...selected, color: nextColor }); };
  const clearAnnotations = () => { const owner = presentationOwner.current; if (!sharing || !owner) return; setAnnotationStrokes([]); setSelectedAnnotationId(null); connection.current?.collaborate('collab-clear', { presenterPeerId: owner, mode: 'draw' }); };
  const speakingChanged = useCallback((speaking) => { setLocalSpeaking(speaking); connection.current?.setPresence({ mic, camera, sharing: Boolean(sharingRef.current), handRaised, speaking }); }, [mic, camera, handRaised]);
  const sendChat = async (body) => { try { const message = await api.postMeetingMessage({ meetingId: meeting.meetingId, body, replyToId: replyTo?.id || '' }); mergeMessage(message); connection.current?.chat(message); setReplyTo(null); return true; } catch (error) { toast(error.message, 'error'); return false; } };
  const reactToMessage = async (message, emoji) => { try { const update = await api.reactToMeetingMessage({ meetingId: meeting.meetingId, messageId: message.id, emoji }); applyChatReaction(update); connection.current?.reactToChat(update); } catch (error) { toast(error.message, 'error'); } };
  const guestLinkStorageKey = meeting?.meetingId ? `galaxy_guest_link_${user.id}_${meeting.meetingId}` : '';
  const guestInviteUrl = (token) => {
    const url = new URL(location.href);
    url.pathname = url.pathname.replace(/\/dist\/index\.html$/, '/'); url.search = ''; url.hash = ''; url.searchParams.set('invite', token);
    return url.href;
  };
  const saveGuestLink = (link) => {
    setGuestLink(link);
    if (guestLinkStorageKey) localStorage.setItem(guestLinkStorageKey, JSON.stringify(link));
  };
  const forgetGuestLink = () => {
    setGuestLink(null);
    if (guestLinkStorageKey) localStorage.removeItem(guestLinkStorageKey);
  };
  const copyGuestLink = async (link = guestLink) => {
    if (!link?.token) return;
    setBusy(true);
    try {
      const status = await api.inspectMeetingShareLink(link.token);
      const current = { ...link, ...status, url: guestInviteUrl(link.token) };
      saveGuestLink(current);
      await navigator.clipboard.writeText(`${meeting.title}\n${current.url}`);
      toast(`Enlace copiado. Quedan ${current.guestsRemaining} de ${current.guestLimit} accesos disponibles.`);
    } catch (error) {
      forgetGuestLink();
      toast(error.message, 'error');
    } finally { setBusy(false); }
  };
  const openGuestLinks = async () => {
    setGuestLinkOpen(true);
    if (!guestLinkStorageKey) return;
    let stored = null;
    try { stored = JSON.parse(localStorage.getItem(guestLinkStorageKey) || 'null'); } catch { localStorage.removeItem(guestLinkStorageKey); }
    setGuestLink(stored?.token ? stored : null);
    if (!stored?.token) { setGuestLink(null); return; }
    setBusy(true);
    try {
      const status = await api.inspectMeetingShareLink(stored.token);
      saveGuestLink({ ...stored, ...status, url: guestInviteUrl(stored.token) });
    } catch {
      forgetGuestLink();
    } finally { setBusy(false); }
  };
  const copyInvite = async (guestLimit = 1) => {
    if (meeting?.role !== 'HOST') {
      await navigator.clipboard.writeText(meeting?.roomCode || '');
      toast('Código de reunión copiado.');
      return;
    }
    setBusy(true);
    try {
      const link = await api.createMeetingShareLink(meeting.meetingId, guestLimit);
      const saved = { ...link, url: guestInviteUrl(link.token), guestsRemaining: link.guestLimit };
      saveGuestLink(saved);
      await navigator.clipboard.writeText(`${meeting.title}\n${saved.url}`);
      toast(`Enlace copiado para ${link.guestLimit} ${link.guestLimit === 1 ? 'invitado' : 'invitados'} sin cuenta.`);
    } catch (error) { toast(error.message, 'error'); } finally { setBusy(false); }
  };
  const openInvites = async () => { setInviteOpen(true); try { setMembers(await api.getMeetingInviteCandidates(meeting.meetingId)); } catch (error) { toast(error.message, 'error'); } };
  const inviteMany = async (selectedMembers) => {
    const outcomes = await Promise.allSettled(selectedMembers.map(async (member) => {
      try { return { member, result: await api.inviteToMeeting({ meetingId: meeting.meetingId, userId: member.id }) }; }
      catch (error) { const failure = new Error(error?.message || 'No fue posible enviar la invitación.'); failure.member = member; throw failure; }
    }));
    const delivered = outcomes.filter((outcome) => outcome.status === 'fulfilled').map((outcome) => outcome.value); const failed = outcomes.filter((outcome) => outcome.status === 'rejected');
    if (delivered.length) {
      const updates = new Map(delivered.map(({ member, result }) => [member.id, result]));
      setMembers((items) => items.map((item) => { const result = updates.get(item.id); return result ? { ...item, invitationId: result.id, invitationStatus: result.status, invitationSeenAt: result.seenAt || null, invitationRespondedAt: null, inviteCount: result.inviteCount } : item; }));
      toast(delivered.length === 1 ? `${delivered[0].member.name} recibió la invitación.` : `${delivered.length} invitaciones fueron enviadas.`);
    }
    if (failed.length) toast(`${failed.length === 1 ? 'Una invitación no pudo enviarse' : `${failed.length} invitaciones no pudieron enviarse`}. ${failed[0].reason?.message || 'Intenta nuevamente.'}`, 'error');
    return { deliveredIds: delivered.map(({ member }) => member.id), failedIds: failed.map((outcome) => outcome.reason?.member?.id).filter(Boolean) };
  };
  const admission = async (participant, admit) => { try { await api[admit ? 'admitMeetingParticipant' : 'denyMeetingParticipant']({ meetingId: meeting.meetingId, participantId: participant.id }); setWaitingParticipants((items) => items.filter((item) => item.id !== participant.id)); toast(admit ? `${participant.name} puede entrar.` : `${participant.name} fue rechazado.`); } catch (error) { toast(error.message, 'error'); } };
  const toggleLock = async () => { try { const result = await api.setMeetingLocked({ meetingId: meeting.meetingId, locked: !meeting.locked }); setMeeting({ ...meeting, locked: result.locked }); toast(result.locked ? 'Sala bloqueada.' : 'Sala desbloqueada.'); } catch (error) { toast(error.message, 'error'); } };
  const toggleParticipantMics = async () => { try { const result = await connection.current?.setParticipantMicsLocked(!participantMicsLocked); if (!result) return; setParticipantMicsLocked(Boolean(result.participantMicsLocked)); setMeeting((current) => ({ ...current, participantMicsLocked: Boolean(result.participantMicsLocked) })); toast(result.participantMicsLocked ? 'Todos los participantes fueron silenciados y no podrán activar el micrófono.' : 'Los participantes ya pueden activar sus micrófonos.'); } catch (error) { toast(error.message, 'error'); } };
  const toggleCollaborationAccess = async () => { try { const result = await connection.current?.setCollaborationEnabled(!collaborationEnabled); if (!result) return; enforceCollaborationAccess(result.collaborationEnabled); setMeeting((current) => ({ ...current, collaborationEnabled: result.collaborationEnabled })); toast(result.collaborationEnabled ? 'Las herramientas de colaboración están disponibles.' : 'Dibujo y control guiado quedaron pausados para todos.'); } catch (error) { toast(error.message, 'error'); } };
  const endMeetingNow = async () => { try { await api.endMeeting({ meetingId: meeting.meetingId }); await connection.current?.endMeeting(); await stopShare(); saveMediaPreferences({ mic: false, camera: false, sharing: false }); disconnect(true); stopMedia(); api.getMyMeetings().then(setMeetings).catch(() => {}); toast('Reunión finalizada para todos.'); } catch (error) { toast(error.message, 'error'); } };
  const endMeeting = () => setConfirmation({ title: 'Finalizar la reunión para todos', body: 'La sala se cerrará para todos los participantes y esta acción no se puede deshacer.', confirmLabel: 'Finalizar reunión', danger: true, action: endMeetingNow });
  const leave = async () => { await stopShare(); saveMediaPreferences({ mic: false, camera: false, sharing: false }); disconnect(true); stopMedia(); toast(meeting?.role === 'HOST' ? 'Saliste; la reunión seguirá activa hasta que la finalices.' : 'Saliste de la reunión.'); api.getMyMeetings().then(setMeetings).catch(() => {}); };
  const restartMeetingNow = async (item) => { setBusy(true); try { const restarted = await api.restartMeeting({ meetingId: item.meetingId || item.id }); setMeetings((items) => [restarted, ...items.filter((current) => current.id !== item.id)]); await connectAccess(restarted); toast('Reunión reiniciada. Solo tú conservaste el acceso de anfitrión.'); } catch (error) { toast(error.message, 'error'); } finally { setBusy(false); } };
  const restartMeeting = (item) => setConfirmation({ title: `Reiniciar “${item.title}”`, body: 'Los participantes anteriores tendrán que volver a ser invitados o admitidos.', confirmLabel: 'Reiniciar reunión', action: () => restartMeetingNow(item) });
  const removeEndedMeetingNow = async (item) => { setBusy(true); try { const result = await api.removeEndedMeeting({ meetingId: item.meetingId || item.id }); setMeetings((items) => items.filter((current) => current.id !== item.id)); toast(result.scope === 'GLOBAL' ? 'Reunión eliminada definitivamente.' : 'Reunión retirada de tu historial.'); } catch (error) { toast(error.message, 'error'); } finally { setBusy(false); } };
  const removeEndedMeeting = (item) => setConfirmation({ title: item.host ? `Eliminar “${item.title}”` : `Quitar “${item.title}”`, body: item.host ? 'La reunión y todos sus registros se eliminarán definitivamente.' : 'La reunión desaparecerá de tu historial personal.', confirmLabel: item.host ? 'Eliminar definitivamente' : 'Quitar del historial', danger: true, action: () => removeEndedMeetingNow(item) });
  const confirmAction = async () => { const current = confirmation; if (!current?.action) return; setConfirmation(null); await current.action(); };

  useEffect(() => {
    if (!joined || !meeting?.scheduledEndsAt) return undefined;
    const remaining = new Date(meeting.scheduledEndsAt).getTime() - Date.now();
    const closeScheduledSession = async () => { await stopShare(); saveMediaPreferences({ mic: false, camera: false, sharing: false }); disconnect(true); stopMedia(); api.getMyMeetings().then(setMeetings).catch(() => {}); toast('La franja programada de esta reunión terminó.', 'info'); };
    if (remaining <= 0) { closeScheduledSession(); return undefined; }
    const timer = setTimeout(closeScheduledSession, Math.min(remaining, 2_147_000_000));
    return () => clearTimeout(timer);
  }, [joined, meeting?.scheduledEndsAt]);

  const remotePresentationEntry = Object.entries(remoteStreams).find(([peerId, stream]) => participants.find((item) => item.peerId === peerId)?.sharing && stream.getVideoTracks().some((track) => track.readyState === 'live'));
  const currentPresentationOwner = sharing ? connection.current?.selfId || null : remotePresentationEntry?.[0] || null;
  const firstRemoteVideo = Object.values(remoteStreams).find((stream) => stream.getVideoTracks().some((track) => track.enabled && track.readyState === 'live'));
  const preferredPipStream = sharing || firstRemoteVideo || (camera && media?.getVideoTracks().some((track) => track.enabled && track.readyState === 'live') ? media : null);
  const pipMirrored = preferredPipStream === media;
  const syncPipSource = async () => {
    const video = pipVideoRef.current; if (!video) return false;
    let stream = preferredPipStream;
    if (stream && pipPlaceholderRef.current) { pipPlaceholderRef.current.close(); pipPlaceholderRef.current = null; }
    if (!stream) {
      if (!pipPlaceholderRef.current) pipPlaceholderRef.current = createMeetingPipPlaceholder(meeting?.title);
      stream = pipPlaceholderRef.current?.stream || null;
    }
    if (!stream) return false;
    if (video.srcObject !== stream) video.srcObject = stream;
    await video.play();
    if (!video.videoWidth || !video.videoHeight) await waitForVideoMetadata(video);
    return true;
  };
  const enterPictureInPicture = async (silent = false) => {
    const video = pipVideoRef.current;
    if (!joined || !video) return;
    try {
      if (document.pictureInPictureElement === video) { await document.exitPictureInPicture(); return; }
      if (video.webkitPresentationMode === 'picture-in-picture') { video.webkitSetPresentationMode('inline'); return; }
      if (!await syncPipSource()) throw new Error('Tu navegador necesita una cámara o pantalla activa para abrir la ventana flotante.');
      if (typeof video.requestPictureInPicture === 'function' && document.pictureInPictureEnabled !== false) await video.requestPictureInPicture();
      else if (typeof video.webkitSetPresentationMode === 'function' && video.webkitSupportsPresentationMode?.('picture-in-picture')) video.webkitSetPresentationMode('picture-in-picture');
      else throw new Error('Tu navegador no admite la ventana flotante de reuniones.');
    } catch (error) { if (!silent && !['NotAllowedError', 'AbortError'].includes(error.name)) toast(error.message, 'info'); }
  };
  useEffect(() => {
    if (presentationOwner.current === currentPresentationOwner) return;
    presentationOwner.current = currentPresentationOwner; resetCollaboration();
    if (!currentPresentationOwner || sharing) return;
    const timer = setTimeout(() => connection.current?.collaborate('collab-state-request', { presenterPeerId: currentPresentationOwner }, currentPresentationOwner), 250);
    return () => clearTimeout(timer);
  }, [currentPresentationOwner]);
  useEffect(() => {
    const video = pipVideoRef.current; if (!video) return undefined;
    const entered = () => setPipActive(true); const left = () => setPipActive(false);
    const webkitChanged = () => setPipActive(video.webkitPresentationMode === 'picture-in-picture');
    video.addEventListener('enterpictureinpicture', entered); video.addEventListener('leavepictureinpicture', left); video.addEventListener('webkitpresentationmodechanged', webkitChanged);
    return () => { video.removeEventListener('enterpictureinpicture', entered); video.removeEventListener('leavepictureinpicture', left); video.removeEventListener('webkitpresentationmodechanged', webkitChanged); };
  }, [meeting?.meetingId]);
  useEffect(() => { if (joined) syncPipSource().catch(() => {}); }, [joined, preferredPipStream, meeting?.meetingId]);
  useEffect(() => {
    if (!joined) { stopMeetingAudioKeepAlive(); return undefined; }
    const releaseAudioSession = claimMeetingAudioSession();
    const context = meetingAudioContext();
    backgroundMicrophoneMode.current = null;
    const syncBackgroundMicrophone = async (background = document.hidden) => {
      if (!connection.current || sharingRef.current) { backgroundMicrophoneMode.current = null; return; }
      const stream = reliableMeetingStream(mediaRef.current, background);
      const tracks = stream.getTracks(); const key = tracks.map((track) => track.id).join(':');
      const attached = connection.current.localStream?.getTracks() || [];
      if (backgroundMicrophoneMode.current === key && tracks.length === attached.length && tracks.every((track) => attached.includes(track))) return;
      backgroundMicrophoneMode.current = key;
      await connection.current.setLocalStream(stream).catch(() => { backgroundMicrophoneMode.current = null; });
    };
    const continueAudio = (background = document.hidden) => { keepMeetingAudioAlive(); syncBackgroundMicrophone(background); };
    const visibilityChanged = () => { continueAudio(document.hidden); };
    const pageHiding = () => { continueAudio(true); }; const pageShowing = () => { continueAudio(false); };
    const recover = () => continueAudio();
    const timer = setInterval(recover, 2500);
    continueAudio(); context?.addEventListener('statechange', recover); document.addEventListener('visibilitychange', visibilityChanged); window.addEventListener('pagehide', pageHiding); window.addEventListener('pageshow', pageShowing); window.addEventListener('focus', recover); window.addEventListener('galaxy:resume-meeting-audio', recover);
    return () => { clearInterval(timer); backgroundMicrophoneMode.current = null; context?.removeEventListener('statechange', recover); document.removeEventListener('visibilitychange', visibilityChanged); window.removeEventListener('pagehide', pageHiding); window.removeEventListener('pageshow', pageShowing); window.removeEventListener('focus', recover); window.removeEventListener('galaxy:resume-meeting-audio', recover); releaseAudioSession(); stopMeetingAudioKeepAlive(); };
  }, [joined, sharing]);
  useEffect(() => {
    const continueOutside = () => { if (document.hidden && joined && !pipActive) { keepMeetingAudioAlive(); enterPictureInPicture(true); } };
    document.addEventListener('visibilitychange', continueOutside);
    return () => document.removeEventListener('visibilitychange', continueOutside);
  }, [joined, pipActive, preferredPipStream]);
  useEffect(() => {
    if (joined) return;
    if (document.pictureInPictureElement === pipVideoRef.current) document.exitPictureInPicture?.().catch(() => {});
    if (pipVideoRef.current?.webkitPresentationMode === 'picture-in-picture') pipVideoRef.current.webkitSetPresentationMode('inline');
    if (pipVideoRef.current) { pipVideoRef.current.pause(); pipVideoRef.current.srcObject = null; }
    pipPlaceholderRef.current?.close(); pipPlaceholderRef.current = null;
  }, [joined]);

  if (!meeting) return <><MeetingLobby busy={busy} meetings={meetings} initialCode={queryCode} onCreate={createMeeting} onJoin={enterMeeting} onResume={(item) => enterMeeting({ roomCode: item.roomCode })} onRestart={restartMeeting} onRemove={removeEndedMeeting} canCreate={canCreate} /><MeetingConfirmationModal confirmation={confirmation} busy={busy} onCancel={() => setConfirmation(null)} onConfirm={confirmAction} /></>;
  if (waiting) return <div className="meeting-waiting surface"><span className="waiting-orbit" /><p className="eyebrow">SALA DE ESPERA</p><h1>{meeting.title}</h1><p>El anfitrión recibió tu solicitud. Esta pantalla entrará automáticamente cuando te admita.</p><strong>{meeting.roomCode}</strong><button className="secondary-button" onClick={() => disconnect(true)}>Cancelar</button></div>;

  const remoteEntries = Object.entries(remoteStreams); const isHost = meeting.role === 'HOST'; const canControlMusic = isHost && String(user.email || '').trim().toLowerCase() === MEETING_MUSIC_CONTROLLER_EMAIL;
  const remotePresentation = remotePresentationEntry;
  const presentationStream = sharing || remotePresentation?.[1];
  const presentationPeer = remotePresentation && participants.find((item) => item.peerId === remotePresentation[0]);
  const presentationSettings = presentationStream?.getVideoTracks()[0]?.getSettings?.() || {}; const presentationAspectRatio = Number(presentationSettings.aspectRatio) || (presentationSettings.width && presentationSettings.height ? presentationSettings.width / presentationSettings.height : 16 / 9);
  const canCollaborate = collaborationEnabled && (Boolean(sharing) || collaborationPermission?.presenterPeerId === currentPresentationOwner);
  return <section className={`meeting-page ${mobilePanelOpen ? 'mobile-panel-open' : ''} ${presentationStream ? 'mobile-presentation-only' : ''}`}>
    {mobilePanelOpen && <button className="meeting-mobile-scrim" type="button" aria-label="Cerrar chat" onClick={() => setMobilePanelOpen(false)} />}
    <button className={`mobile-chat-fab ${mobilePanelOpen ? 'active' : ''} ${messagePulse ? 'message-pulse' : ''}`} type="button" disabled={!joined} onClick={() => { setSideTab('chat'); setMobilePanelOpen((open) => !open); }}><MessageCircle /><span>{mobilePanelOpen ? 'Cerrar chat' : 'Abrir chat'}</span>{unreadMessages > 0 && <i aria-label={`${unreadMessages} mensajes sin leer`}>{unreadMessages}</i>}</button>
    <div className="meeting-top"><div><p className="eyebrow">REUNIÓN ACTIVA</p><h1>{meeting.title}</h1><MeetingDuration startedAt={meeting.startsAt} /></div><div className="meeting-top-controls"><MeetingMusicPlayer tracks={musicTracks} state={musicState} canControl={canControlMusic} voiceActive={localSpeaking || participants.some((participant) => participant.speaking)} open={musicOpen} onToggleOpen={() => setMusicOpen((value) => !value)} onCommand={controlMeetingMusic} onUpload={uploadMeetingMusic} uploading={musicUploading} /><div className="meeting-top-actions"><button className={`secondary-button ${pipActive ? 'active' : ''}`} disabled={!joined} onClick={() => enterPictureInPicture()} title="Mantener la reunión visible al cambiar de aplicación"><PictureInPicture2 /> {pipActive ? 'Cerrar ventana' : 'Ventana flotante'}</button><button className="secondary-button" onClick={() => isHost ? openGuestLinks() : copyInvite()}><Copy /> {isHost ? 'Invitados sin cuenta' : meeting.roomCode}</button>{isHost && <button className="secondary-button" onClick={openInvites}><UserPlus /> Invitar usuarios</button>}{isHost && <button className={`secondary-button participant-mic-lock ${participantMicsLocked ? 'active' : ''}`} onClick={toggleParticipantMics}>{participantMicsLocked ? <Mic /> : <MicOff />} {participantMicsLocked ? 'Permitir micrófonos' : 'Silenciar a todos'}</button>}<div className={`secure-pill ${status} ${relayReady === false ? 'relay-missing' : ''}`}><ShieldCheck /> {status === 'connected' ? relayReady ? 'WebRTC + TURN' : 'WebRTC sin relay' : status === 'signaling' ? 'Conectando…' : 'Fuera de línea'}</div></div></div></div>
    <div className="meeting-grid">
      <div className={`meeting-stage-shell ${sharing ? 'has-analysis-tools' : ''}`}>
      <div className={`meeting-stage ${presentationStream ? 'presenting' : ''}`}>
        {presentationStream ? <><VideoSurface presentation stream={presentationStream} name={sharing ? 'Tu pantalla' : `${presentationPeer?.name || 'Participante'} · pantalla`} avatarSeed={sharing ? user.id : presentationPeer?.userId} avatar={sharing ? user.avatar : presentationPeer?.avatar} membership={sharing ? user.membership : presentationPeer?.membership} muted playAudio={false} /><span className="presenter-label">{sharing ? 'Tu pantalla · compartiendo por WebRTC' : `${presentationPeer?.name || 'Participante'} está compartiendo`}</span>{sharing && shareHasAudio && <button className={`presentation-audio-toggle ${shareAudioEnabled ? 'active' : ''}`} type="button" aria-pressed={shareAudioEnabled} title={shareAudioEnabled ? 'Silenciar sonido de la pantalla compartida' : 'Activar sonido de la pantalla compartida'} onClick={toggleSharedAudio}>{shareAudioEnabled ? <Volume2 /> : <VolumeX />}<span>{shareAudioEnabled ? 'Sonido compartido' : 'Sonido silenciado'}</span></button>}<CollaborationOverlay active={canCollaborate && Boolean(collaborationMode)} mode={collaborationMode} tool={sharing ? annotationTool : 'pen'} color={collaborationColor} strokes={annotationStrokes} cursors={remoteCursors} aspectRatio={presentationAspectRatio} onPoint={sendCollaborationPoint} onChange={updateAnnotation} onDelete={deleteAnnotation} onSelectionChange={setSelectedAnnotationId} /></> : <div className="video-grid"><VideoSurface stream={media} name={`${user.name} · Tú`} avatarSeed={user.id} avatar={user.avatar} membership={user.membership} muted mirrored speaking={localSpeaking} handRaised={handRaised} />{remoteEntries.map(([peerId, stream]) => { const peer = participants.find((item) => item.peerId === peerId); return <VideoSurface key={peerId} stream={stream} name={peer?.name || 'Participante'} avatarSeed={peer?.userId || peerId} avatar={peer?.avatar} membership={peer?.membership} playAudio={false} speaking={peer?.speaking} handRaised={peer?.handRaised} />; })}</div>}
        <MeetingAudioLayer streams={remoteStreams} onBlockedChange={setAudioBlocked} onKeepAlive={keepMeetingAudioAlive} />
        {audioBlocked && <button className="meeting-audio-unlock" onClick={() => window.dispatchEvent(new Event('galaxy:resume-meeting-audio'))}><Volume2 /> Activar sonido de la reunión</button>}
        <div className="floating-chat-layer" aria-live="polite">{floatingMessages.map((item) => <article className="floating-chat-message" key={item.id}><ConstellationAvatar className="floating-message-avatar" seed={item.senderId} name={item.senderName} src={item.senderAvatar} membership={membershipForAvatar({ username: item.senderUsername, membership: item.senderMembership })} /><span><strong>{item.senderName}</strong><p>{item.body}</p></span></article>)}</div>
        {presentationStream && <div className={`collaboration-toolbar glass ${collaborationEnabled ? '' : 'disabled'}`}><button className={collaborationMode === 'draw' ? 'active' : ''} disabled={!collaborationEnabled || Boolean(requestedCollaboration)} title={!collaborationEnabled ? 'El administrador pausó la colaboración' : collaborationMode === 'draw' ? 'Haz clic nuevamente para dejar de dibujar' : 'Solicitar o activar dibujo'} onClick={() => selectCollaborationMode('draw', remotePresentation?.[0])}><Pencil /> {requestedCollaboration?.mode === 'draw' ? 'Esperando permiso' : collaborationMode === 'draw' ? 'Dejar de dibujar' : 'Dibujar'}</button><button className={collaborationMode === 'pointer' ? 'active' : ''} disabled={!collaborationEnabled || Boolean(requestedCollaboration)} title={!collaborationEnabled ? 'El administrador pausó la colaboración' : collaborationMode === 'pointer' ? 'Haz clic nuevamente para detener el control guiado' : 'Solicitar o activar control guiado'} onClick={() => selectCollaborationMode('pointer', remotePresentation?.[0])}><MousePointer2 /> {requestedCollaboration?.mode === 'pointer' ? 'Esperando permiso' : collaborationMode === 'pointer' ? 'Detener control guiado' : 'Control guiado'}</button>{sharing && <><label className="annotation-color" title={selectedAnnotationId ? 'Cambiar color del elemento seleccionado' : 'Color de anotación'}><input type="color" value={collaborationColor} disabled={!collaborationEnabled} onChange={(event) => changeAnnotationColor(event.target.value)} /></label><button disabled={!collaborationEnabled} onClick={clearAnnotations}><Eraser /> Limpiar</button></>}{isHost && <label className={`collaboration-access-toggle ${collaborationEnabled ? 'active' : ''}`} title="Permitir dibujo y control guiado durante la reunión"><input type="checkbox" checked={collaborationEnabled} onChange={toggleCollaborationAccess} /><span><ShieldCheck />{collaborationEnabled ? 'Colaboración activa' : 'Colaboración pausada'}</span></label>}</div>}
        <div className="reaction-layer">{reactions.map((item) => <CosmicReaction reaction={item.emoji} senderName={item.senderName} soundManaged={item.soundManaged} key={item.id} />)}</div>
        <div className="cosmic-reaction-launcher" role="group" aria-label="Reacciones cósmicas">{COSMIC_REACTIONS.map((item) => <button className={item.launcherClass || ''} type="button" disabled={!joined} title={`${item.label} para todos`} aria-label={`${item.label} para todos`} key={item.id} onClick={() => react(item.id)}>{item.asset ? <img src={item.asset} alt="" /> : <span>{item.icon}</span>}</button>)}</div>
        <video className={`meeting-pip-source ${pipMirrored ? 'mirrored' : ''}`} ref={pipVideoRef} muted playsInline autoPlay aria-hidden="true" />
      </div>
      {sharing && <AnalysisToolRail tool={annotationTool} open={analysisToolsOpen} disabled={!collaborationEnabled} onToggle={() => setAnalysisToolsOpen((current) => !current)} onSelect={chooseAnalysisTool} />}
      </div>
      <aside className="meeting-side"><div className="meeting-side-tabs"><button className={sideTab === 'people' ? 'active' : ''} onClick={() => setSideTab('people')}><Users /> Personas <span>{participants.length + 1}</span></button><button className={sideTab === 'chat' ? 'active' : ''} onClick={() => setSideTab('chat')}><MessageCircle /> Chat <span className={`chat-count ${messagePulse ? 'pulse' : ''}`}>{messages.length}</span></button></div>{sideTab === 'people' ? <><div className="people-list"><div className={`person ${mic ? 'mic-on' : 'mic-off'} ${localSpeaking ? 'speaking' : ''}`}><ConstellationAvatar className="avatar avatar-sm" seed={user.id} name={user.name} src={user.avatar} membership={user.membership} /><span>{user.name} · Tú {isHost && <small>Anfitrión</small>}</span>{handRaised && <Hand className="participant-hand-indicator" aria-label="Mano alzada" />}<AudioMeter stream={media} enabled={mic} onSpeakingChange={speakingChanged} />{mic ? <Mic className="participant-mic-indicator" /> : <MicOff className="participant-mic-indicator" />}</div>{participants.map((peer) => <div className={`person ${peer.mic ? 'mic-on' : 'mic-off'} ${peer.speaking ? 'speaking' : ''}`} key={peer.peerId}><ConstellationAvatar className="avatar avatar-sm" seed={peer.userId || peer.peerId} name={peer.name} src={peer.avatar} membership={membershipForAvatar(peer)} /><span>{peer.name}<small>{peer.role === 'HOST' ? 'Anfitrión' : peerStates[peer.peerId] === 'connected' ? 'Audio P2P conectado' : 'Enlazando medios'}</small></span>{peer.handRaised && <Hand className="participant-hand-indicator" aria-label="Mano alzada" />}<AudioMeter stream={remoteStreams[peer.peerId]} enabled={peer.mic} />{isHost && peer.role !== 'HOST' && peer.mic ? <button className="host-mute participant-mic-indicator" title="Silenciar participante" onClick={() => connection.current?.mutePeer(peer.peerId)}><Mic /></button> : peer.mic ? <Mic className="participant-mic-indicator" /> : <MicOff className="participant-mic-indicator" />}</div>)}</div>{isHost && waitingParticipants.length > 0 && <div className="waiting-list"><p className="eyebrow">ESPERANDO ({waitingParticipants.length})</p>{waitingParticipants.map((item) => <div className="person" key={item.id}><ConstellationAvatar className="avatar avatar-sm" seed={item.userId} name={item.name} src={item.avatar} membership={membershipForAvatar(item)} /><span>{item.name}<small>@{item.username}</small></span><button title="Admitir" onClick={() => admission(item, true)}><Check /></button><button title="Rechazar" onClick={() => admission(item, false)}><X /></button></div>)}</div>}<div className="meeting-side-footer"><button className="secondary-button" onClick={() => isHost ? openGuestLinks() : copyInvite()}><Copy /> {isHost ? 'Enlace para invitados' : 'Copiar código'}</button>{isHost && <button className="secondary-button" onClick={toggleLock}>{meeting.locked ? <Unlock /> : <Lock />} {meeting.locked ? 'Desbloquear' : 'Bloquear sala'}</button>}</div></> : <ChatPanel messages={messages} user={user} participants={participants} replyTo={replyTo} setReplyTo={setReplyTo} onSend={sendChat} onReact={reactToMessage} />}</aside>
    </div>
    <div className="control-dock glass">
      <button type="button" className={mic ? 'active' : ''} disabled={!joined || (meeting.role !== 'HOST' && participantMicsLocked)} title={meeting.role !== 'HOST' && participantMicsLocked ? 'Micrófono bloqueado por el anfitrión' : ''} onClick={() => toggleTrack('audio')}>{mic ? <Mic /> : <MicOff />}<AudioMeter stream={media} enabled={mic} onSpeakingChange={speakingChanged} /><span>{meeting.role !== 'HOST' && participantMicsLocked ? 'Bloqueado' : mic ? 'Silenciar' : 'Activar audio'}</span></button>
      <button type="button" className={camera ? 'active' : ''} disabled={!joined} onClick={() => toggleTrack('video')}>{camera ? <Camera /> : <CameraOff />}<span>{camera ? 'Apagar cámara' : 'Iniciar video'}</span></button>
      <div className="share-wrap">
        <button type="button" className={sharing ? 'active' : ''} disabled={!joined} onClick={handleShareClick}><MonitorUp /><span>{sharing ? 'Detener' : 'Compartir'}</span></button>
        {shareMenu && <div className="share-menu desktop-action-menu glass">
          <button type="button" onClick={() => capture(false)}><MonitorUp />Pantalla, ventana o pestaña<span>{canCaptureDisplay() ? 'Selector seguro del navegador' : 'Requiere permiso de grabación de pantalla del sistema'}</span></button>
          <button type="button" onClick={() => capture(true)} disabled={!canCaptureDisplay()}><span className="crop-icon" />Área personalizada<span>{savedCrop ? 'Reutilizar el recorte guardado' : 'Captura autorizada + recorte local'}</span></button>
          {user.role === 'ADMIN' && <button type="button" onClick={() => capture(false, true)} disabled={!canCaptureDisplay()}><ShieldCheck />Pantalla con cobertura de datos<span>Opcional · cubre nombres antes de transmitir</span></button>}
          <button type="button" onClick={shareRearCamera}><Camera />Cámara trasera o documento<span>Alternativa compatible con móviles y tablets</span></button>
        </div>}
      </div>
      <button type="button" className={`hand-control ${handRaised ? 'active raised' : ''}`} disabled={!joined} aria-pressed={handRaised} onClick={toggleHand}><Hand /><span>{handRaised ? 'Bajar mano' : 'Alzar mano'}</span></button>
      <div className="reaction-wrap">
        <button type="button" disabled={!joined} aria-expanded={reactionMenu} onClick={() => { setReactionMenu((open) => !open); setShareMenu(false); }}><SmilePlus /><span>Reaccionar</span></button>
        {reactionMenu && <div className="reaction-menu desktop-action-menu glass">{EMOJIS.map((emoji) => <button type="button" key={emoji} onClick={() => react(emoji)}>{emoji}</button>)}</div>}
      </div>
      <button type="button" className="leave-control" onClick={leave}><PhoneOff /><span>Salir</span></button>
      {isHost && <button type="button" className="end-control" onClick={endMeeting}><X /><span>Finalizar</span></button>}
    </div>
    {shareMenu && <div className="share-menu mobile-action-menu glass">
      <button type="button" onClick={() => capture(false)}><MonitorUp />Pantalla, ventana o pestaña<span>{canCaptureDisplay() ? 'Selector seguro del navegador' : 'Requiere permiso de grabación de pantalla del sistema'}</span></button>
      <button type="button" onClick={() => capture(true)} disabled={!canCaptureDisplay()}><span className="crop-icon" />Área personalizada<span>{savedCrop ? 'Reutilizar el recorte guardado' : 'Captura autorizada + recorte local'}</span></button>
      {user.role === 'ADMIN' && <button type="button" onClick={() => capture(false, true)} disabled={!canCaptureDisplay()}><ShieldCheck />Pantalla con cobertura de datos<span>Opcional · cubre nombres antes de transmitir</span></button>}
      <button type="button" onClick={shareRearCamera}><Camera />Cámara trasera o documento<span>Alternativa compatible con móviles y tablets</span></button>
    </div>}
    {reactionMenu && <div className="reaction-menu mobile-action-menu glass">{EMOJIS.map((emoji) => <button type="button" key={emoji} onClick={() => react(emoji)}>{emoji}</button>)}</div>}
    {cropSource && <CropEditor stream={cropSource} initialCrop={savedCrop} onConfirm={confirmCrop} onCancel={stopShare} />}{privacySource && <PrivacyMaskEditor stream={privacySource} initialMasks={savedMasks} onConfirm={confirmPrivacyMasks} onCancel={stopShare} />}{inviteOpen && <InvitePanel members={members} onlineUserIds={onlineUserIds} onInviteMany={inviteMany} onClose={() => setInviteOpen(false)} />}{guestLinkOpen && <GuestLinkModal busy={busy} link={guestLink} onCreate={copyInvite} onCopy={() => copyGuestLink()} onClose={() => setGuestLinkOpen(false)} />}<CollaborationRequestModal request={collaborationRequest} onRespond={respondCollaboration} /><MeetingConfirmationModal confirmation={confirmation} busy={busy} onCancel={() => setConfirmation(null)} onConfirm={confirmAction} />
  </section>;
}
