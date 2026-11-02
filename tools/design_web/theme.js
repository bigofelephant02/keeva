import {argbFromHex, hexFromArgb, Hct, SchemeTonalSpot, SchemeFidelity} from '@material/material-color-utilities';
const requestedSeed = new URLSearchParams(location.search).get('seed');
let seed = /^#[0-9a-fA-F]{6}$/.test(requestedSeed ?? '') ? requestedSeed.toLowerCase() : '#4f5bd5';
if (new URLSearchParams(location.search).get('mode') === 'dark') document.body.classList.add('dark');
const picker = document.querySelector('#seed');
const contrast = document.querySelector('#contrast');
const variant = document.querySelector('#variant');
function apply() {
  const Scheme = variant.value === 'fidelity' ? SchemeFidelity : SchemeTonalSpot;
  const s = new Scheme(Hct.fromInt(argbFromHex(seed)), document.body.classList.contains('dark'), Number(contrast.value), '2021');
  const roles = {bg:'surfaceContainerLow',nav:'surfaceContainer',surface:'surface',panel:'surfaceContainerLowest',ink:'onSurface',muted:'onSurfaceVariant',line:'outlineVariant',outline:'outline',primary:'primary','on-primary':'onPrimary',selected:'primaryContainer','on-selected':'onPrimaryContainer',soft:'surfaceContainerHigh',secondary:'secondary','secondary-container':'secondaryContainer','on-secondary-container':'onSecondaryContainer',tertiary:'tertiary','tertiary-container':'tertiaryContainer','on-tertiary-container':'onTertiaryContainer',error:'error','error-container':'errorContainer','on-error-container':'onErrorContainer'};
  for(const [css,role] of Object.entries(roles))document.body.style.setProperty('--'+css,hexFromArgb(s[role]));
  // Neutral workspace surfaces stay independent of the dynamic source hue.
  const neutral = document.body.classList.contains('dark')
    ? {bg:'#181818',nav:'#222222',surface:'#242424',panel:'#1e1e1e',soft:'#2d2d2d',ink:'#e7e7e7',muted:'#b0b0b0',line:'#383838',outline:'#858585'}
    : {bg:'#eeeeee',nav:'#f3f3f3',surface:'#fafafa',panel:'#ffffff',soft:'#eeeeee',ink:'#242424',muted:'#666666',line:'#e3e3e3',outline:'#858585'};
  for (const [css, value] of Object.entries(neutral)) document.body.style.setProperty('--'+css,value);
  picker.value=seed;
  document.querySelector('#seedvalue').textContent=seed.toUpperCase();
  document.querySelectorAll('.swatches button').forEach(b=>b.setAttribute('aria-pressed',b.dataset.seed===seed));
  document.querySelector('#rolechips').innerHTML=[['primary','onPrimary','主要操作'],['secondaryContainer','onSecondaryContainer','次要操作'],['primaryContainer','onPrimaryContainer','选中状态'],['tertiaryContainer','onTertiaryContainer','辅助强调'],['errorContainer','onErrorContainer','错误反馈']].map(([bg,fg,label])=>`<span style="background:${hexFromArgb(s[bg])};color:${hexFromArgb(s[fg])}" title="${bg}: ${hexFromArgb(s[bg])} / ${fg}: ${hexFromArgb(s[fg])}">${label}</span>`).join('');
}
window.setColor=(color)=>{seed=color;apply()};
window.toggleTheme=()=>{document.body.classList.toggle('dark');apply()};
picker.addEventListener('input',()=>{seed=picker.value;apply()});
contrast.addEventListener('change',apply);variant.addEventListener('change',apply);apply();
