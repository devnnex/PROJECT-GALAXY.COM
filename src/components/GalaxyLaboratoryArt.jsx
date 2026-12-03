import { useId } from 'react';
import '../galaxy-laboratory-art.css';

export default function GalaxyLaboratoryArt() {
  const id = useId().replace(/:/g, '');
  return <div className="gl-bottle-art" aria-hidden="true">
    <img src={`${import.meta.env.BASE_URL}galaxy-labs-flasks-transparent.png`} width="1122" height="1402" alt="" decoding="async" />
    <svg className="gl-bottle-effects" viewBox="0 0 1122 1402" fill="none">
      <defs><clipPath id={`${id}-violet`}><path d="M563 680Q795 712 1033 676L1040 964Q1049 1093 831 1094L717 1090Q542 1084 540 969Z" /></clipPath><clipPath id={`${id}-cyan`}><path d="M112 930Q262 951 432 906L453 1041Q470 1128 301 1133Q149 1147 129 1050Z" /></clipPath></defs>
      {[['violet', 27, 565, 455, 1069, 385], ['cyan', 17, 141, 275, 1103, 180]].map(([color, count, left, width, bottom, rise]) => <g key={color} clipPath={`url(#${id}-${color})`} className={`gl-bottle-particles ${color}`}>
        {Array.from({ length: count }, (_, index) => <circle key={index} className="gl-bottle-bubble" cx={left + (index * 73 % width)} cy={bottom - (index % 3) * 13} r={2 + index % 4} style={{ '--rise': `${-rise}px`, '--drift': `${index % 2 ? 12 : -9}px`, '--delay': `${-(index * 1.37)}s`, '--duration': `${4.2 + index % 5 * .7}s` }} />)}
        {Array.from({ length: 16 }, (_, index) => <path key={`spark-${index}`} className="gl-bottle-spark" d={`M${left + index * 89 % width} ${bottom - 30 - index * 47 % (rise - 35)}h10m-5 -5v10`} style={{ '--delay': `${-(index * .41)}s` }} />)}
      </g>)}
      <ellipse className="gl-bottle-surface violet" cx="797" cy="678" rx="227" ry="16" />
      <ellipse className="gl-bottle-surface cyan" cx="275" cy="923" rx="155" ry="12" transform="rotate(-4 275 923)" />
      <path className="gl-bottle-vapor violet" d="M800 310C716 246 940 231 846 142C777 88 865 79 873 35" />
      <path className="gl-bottle-vapor cyan" d="M261 618C345 539 193 527 279 460C316 428 289 411 292 391" />
    </svg>
  </div>;
}
