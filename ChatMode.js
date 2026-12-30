// Isolated WebKit world. Do not inspect messages, account identifiers or private requests.
(() => {
  'use strict';
  if (self !== top || location.origin !== 'https://chatgpt.com') return;
  const tell = key => window.webkit.messageHandlers.mandooMode.postMessage(key);
  const visible = e => !!e && e.getClientRects().length && !e.closest('[hidden],[aria-hidden=true]');
  const label = e => (e.getAttribute('aria-label') || e.textContent || '').trim().toLowerCase();
  const work = /^(work|codex|업무|작업|워크|코덱스)(?:$|\s|[(:])/i;
  const chat = /^(chat|채팅|챗|대화|일반 채팅|채팅 모드|chat mode)$/i;
  const denyURL = u => /^\/(?:work|codex|tasks|workspace-agents|agent)(?:\/|$)/i.test(u.pathname) ||
    [...u.searchParams].some(([k,v])=>/^(mode|surface|intent|tool)$/i.test(k) && /^(work|codex|agent)$/i.test(v));
  const selected=e=>['aria-pressed','aria-selected','aria-checked'].some(key=>e.getAttribute(key)==='true') ||
                     ['active','checked'].includes(e.dataset.state);
  const seen=new WeakSet();
  let last,scheduled=false;
  function pair() {
    for(const g of document.querySelectorAll('[role=group][aria-label],[role=tablist],[data-testid=mode-switcher]')) {
      if(!visible(g) || g.closest('aside,nav,article,[data-message-author-role]'))continue;
      const group=[...g.querySelectorAll('button,[role=tab],[role=radio]')].filter(visible);
      const c=group.find(e=>chat.test(label(e))),w=group.find(e=>work.test(label(e)));
      if (c && w) return {c,w};
    }
  }
  function mode(auto) {
    if (denyURL(new URL(location.href))) return 'blocked';
    if (/^\/(auth|login|signup|api\/auth|verify)\b/.test(location.pathname)) return 'auth';
    const group=pair();
    if (group && selected(group.w)) {
      if (auto && location.pathname==='/' && !seen.has(group.c) && !group.c.disabled) {
        seen.add(group.c);
        setTimeout(()=>{ if (group.c.isConnected && selected(group.w) && location.pathname==='/') {group.c.click(); change();} },0);
      }
      return 'blocked';
    }
    if ([...document.querySelectorAll('[data-codex-composer],[data-work-composer],form[data-composer-mode=work],form[data-mode=codex],form[data-thread-find-composer=true]:not([data-chatgpt-composer])')].some(visible)) return 'blocked';
    if (group && selected(group.c)) return 'chat';
    if ([...document.querySelectorAll('form[data-logged-out]:not([data-logged-out=false])')].some(visible)) return 'guest';
    if ([...document.querySelectorAll('form[data-chatgpt-composer]:not([data-chatgpt-composer=false]),#prompt-textarea,#mobile-composer-prompt')].some(visible)) return 'standard';
    return 'neutral';
  }
  function change() {
    scheduled=false;

    const now=mode(true);
    if(now!==last) { last=now; tell(now); }
  }
  function refresh() {
    if (!scheduled && !document.hidden) {scheduled=true; queueMicrotask(change);}
  }
  function check(event) {
    const target=event.target;
    if (!(target instanceof Element)) return;
    const button=target.closest('a,button,[role=button],[role=tab],[role=radio],[role=menuitem]');
    if(button && button.closest('article,[data-message-author-role]'))return;
    let deny=false;
    if (button && event.type==='click') {
      if(button.tagName==='A' && button.href) {
        try {const dest=new URL(button.href, location.href);deny=dest.origin===location.origin && denyURL(dest);}catch{}
      }
      const group=pair();
      if (button===group?.c) return;
      deny=deny || button===group?.w || /^(switch to work|open in codex|work로 전환|codex로 전환|코덱스로 전환)$/i.test(label(button));
    }
    if(!deny && (event.type==='submit' || (event.type==='keydown' && event.key==='Enter' && !event.isComposing)
      || (event.type==='click' && button?.matches('[type=submit],[data-testid=send-button],#composer-submit-button')))) {
      deny=mode(false)==='blocked' && !target.closest('[role=dialog],#cookie-consent,form[data-auth-provider]');
    }
    if(deny){event.preventDefault();event.stopImmediatePropagation();tell('denied');refresh();}
  }
  for(const e of ['click','keydown','submit'])window.addEventListener(e,check,true);
  // Avoid a polling loop or a full DOM scan for every streamed token.
  let timer;
  new MutationObserver(records=>{
    if(document.hidden || timer)return;
    if (records.every(x=>x.type==='childList' && x.target.closest?.('article,[data-message-author-role]'))) return;
    timer=setTimeout(()=>{timer=null;refresh();},180);
  }).observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:['aria-pressed','aria-selected','aria-checked','data-chatgpt-composer','data-mode','data-composer-mode']});
  for(const e of ['visibilitychange','pageshow','popstate','DOMContentLoaded'])window.addEventListener(e,refresh,true);
  window.mandooModeCheck=()=>mode(false);
  document.addEventListener('DOMContentLoaded',change,{once:true});
  window.addEventListener('load',change,{once:true});
  refresh();
})();
