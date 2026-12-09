(() => {
'use strict';
const $ = s => document.querySelector(s), root = document.documentElement, media = matchMedia('(prefers-reduced-motion: reduce)');
const motion = $('#motion'), canvas = $('#voice'), ctx = canvas.getContext('2d');
let paused = media.matches, visible = true, frame = 0, tick = 0, last = 0, scrollFrame = 0, scrollPhase = 0, mx = 0, my = 0;
try { paused ||= localStorage.getItem('js-motion') === 'off'; } catch {}
function draw() {
 if (!ctx) return;
 const w=canvas.clientWidth,h=canvas.clientHeight,d=Math.min(devicePixelRatio||1,2);
 if (!w||!h) return;
 if(canvas.width!==Math.round(w*d)||canvas.height!==Math.round(h*d)){canvas.width=Math.round(w*d);canvas.height=Math.round(h*d);}
 ctx.setTransform(d,0,0,d,0,0);ctx.clearRect(0,0,w,h);
 const t = paused ? 0 : tick, sc=paused?0:scrollPhase, rad=Math.min(w*.32,h*.38),cx=w*.5,cy=h*.50;
 const angle=-.42+(paused?0:mx*.08),ca=Math.cos(angle),sa=Math.sin(angle), tau=2*Math.PI;
 // A voiceprint wound around a torus: every contour is a cross-section of the same signal.
 const rings=[];
 for(let i=0;i<166;i++){
   const u=i/166*tau, z=Math.sin(u+.19), pts=[];
   const radius=1+.09*Math.sin(3*u+t*.65)+.06*Math.cos(5*u-t*.29);
   const thick=.29+.105*Math.sin(3*u-t*.58+sc)+.052*Math.sin(7*u+t*.51);
   for(let j=0;j<=40;j++){
     const v=j/40*tau, tube=thick*(1+.13*Math.cos(3*v+2*u+t*.3));
     const X=(radius+tube*Math.cos(v))*Math.cos(u);
     const Y=(radius+tube*Math.cos(v))*Math.sin(u)*(.63+(paused?0:my*.04)) + tube*Math.sin(v)*.85 + .17*Math.sin(u*2+t*.38+sc*.65);
     pts.push([cx+rad*(X*ca-Y*sa),cy+rad*(X*sa+Y*ca)]);
   }
   rings.push({pts,z,lit:.5+.5*Math.cos(u+1.55+t*.18)});
 }
 rings.sort((a,b)=>a.z-b.z);
 for(const {pts,z,lit} of rings){ctx.beginPath();pts.forEach(([x,y],i)=>i?ctx.lineTo(x,y):ctx.moveTo(x,y));ctx.closePath();const a=.42+.4*lit;ctx.fillStyle=`rgba(18,29,15,${.18+.1*z})`;ctx.fill();ctx.strokeStyle=`rgba(${120+Math.round(88*lit)},${166+Math.round(89*lit)},${74+Math.round(33*lit)},${a})`;ctx.lineWidth=.65+lit*.57;ctx.stroke();}
}
function animate(now){frame=0;if(paused||!visible||document.hidden)return;if(now-last>=32){tick+=Math.min((now-last)/1000,.06);last=now;draw();}frame=requestAnimationFrame(animate);}
function sync(){if(frame)cancelAnimationFrame(frame);frame=0;root.toggleAttribute('data-still',paused);motion.textContent=paused?'▷':'Ⅱ';const label=paused?'Resume animations':'Pause animations';motion.setAttribute('aria-label',label);motion.title=label;draw();if(!paused&&visible&&!document.hidden){last=performance.now();frame=requestAnimationFrame(animate);}}
motion.hidden=false;motion.onclick=()=>{paused=!paused;try{localStorage.setItem('js-motion',paused?'off':'on');}catch{}sync();if(paused)finishDemo();};media.addEventListener('change',e=>{paused=e.matches;sync();if(paused)finishDemo();});
new ResizeObserver(draw).observe(canvas);new IntersectionObserver(([e])=>{visible=e.isIntersecting;sync();}).observe(canvas);document.addEventListener('visibilitychange',sync);
canvas.addEventListener('pointermove',e=>{const r=canvas.getBoundingClientRect();mx=(e.clientX-r.left)/r.width-.5;my=(e.clientY-r.top)/r.height-.5;});canvas.addEventListener('pointerleave',()=>{mx=my=0;});
function scrollUpdate(){scrollFrame=0;const total=root.scrollHeight-innerHeight;root.style.setProperty('--read',total>0?Math.min(1,Math.max(0,scrollY/total)):0);scrollPhase=Math.min(2,scrollY/Math.max(1,innerHeight));previewOnScroll();const y=$('.demo').getBoundingClientRect().top;root.style.setProperty('--tilt',`${Math.max(-3,Math.min(4,(y-innerHeight*.38)/75))}deg`);}
addEventListener('scroll',()=>{if(!scrollFrame)scrollFrame=requestAnimationFrame(scrollUpdate);},{passive:true});addEventListener('resize',scrollUpdate);sync();
const observer=new IntersectionObserver(items=>{for(const e of items)if(e.isIntersecting){if(!paused)e.target.classList.add('rise');observer.unobserve(e.target);}},{threshold:.14});document.querySelectorAll('.story h2,.notepad h3,.langstage h2,.install h2,.pin').forEach(el=>observer.observe(el));
const play=$('#play'), output=$('#typed'), phase=$('#phase'), text='Meet me at the studio at four.';let timer=0, manual=false;
function previewOnScroll(){
 if(paused || manual)return;
 const y=$('.demo').getBoundingClientRect().top;
 const position=Math.min(1,Math.max(0,(innerHeight*.87-y)/(innerHeight*.50)));
 const stage=position<.13?'Listening':position<1?'Transcribing':'Inserted';
 if(phase.textContent!==stage)phase.textContent=stage;
 output.textContent=text.slice(0,Math.round(text.length*Math.max(0,(position-.13)/.87)));
}
scrollUpdate();
function finishDemo(){clearTimeout(timer);output.textContent=text;phase.textContent='Inserted';play.disabled=false;play.textContent='Replay demo ↻';}
play.hidden=false;play.onclick=()=>{manual=true;clearTimeout(timer);if(paused){finishDemo();return;}play.disabled=true;phase.textContent='Listening';output.textContent='';timer=setTimeout(()=>{phase.textContent='Transcribing';let i=0;function type(){output.textContent=text.slice(0,++i);if(i<text.length)timer=setTimeout(type,32);else finishDemo();}timer=setTimeout(type,350);},650);};
const notes=['Choose a quiet place for the interview.','Bookmark: window light for the first shot.','Action: record a test take before lunch.'];document.querySelectorAll('[data-note]').forEach(b=>b.onclick=()=>{document.querySelectorAll('[data-note]').forEach(n=>n.setAttribute('aria-pressed',String(n===b)));$('#stamp').textContent=b.querySelector('time').textContent;$('#annotation').textContent=notes[+b.dataset.note];if(!paused)$('#annotation').animate([{opacity:.25,transform:'translateY(5px)'},{opacity:1,transform:'none'}],{duration:250});});
document.querySelectorAll('[data-lang]').forEach(b=>b.onclick=()=>{const vi=b.dataset.lang==='vi',p=$('#phrase');document.querySelectorAll('[data-lang]').forEach(n=>n.setAttribute('aria-pressed',String(n===b)));p.lang=b.dataset.lang;const em=document.createElement('em');em.textContent=vi?' ở Hà Nội.':' in Hanoi.';p.replaceChildren(document.createTextNode(vi?'Hẹn gặp lại':'See you'),em);if(!paused)p.animate([{opacity:.15,transform:'translateY(8px)'},{opacity:1,transform:'none'}],{duration:310});});
})();