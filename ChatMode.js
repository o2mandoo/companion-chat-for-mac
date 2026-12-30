// Isolated WebKit world. Do not inspect messages, account identifiers or private requests.
(() => {
  'use strict';
  if (self !== top || location.origin !== 'https://chatgpt.com') return;
  const tell = key => window.webkit.messageHandlers.mandooMode.postMessage(key);
  const visible = e => !!e && e.getClientRects().length && !e.closest('[hidden],[aria-hidden=true],[inert]') &&
    getComputedStyle(e).visibility === 'visible' &&
    (!e.checkVisibility || e.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}));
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
  // The thread finder attribute also appears on ordinary Chat forms. An
  // absent Chat attribute or a different editor elsewhere is not a mode switch.
  const restricted = [
    '[data-codex-composer]:not([data-codex-composer="false" i],[data-codex-composer="0"])',
    '[data-work-composer]:not([data-work-composer="false" i],[data-work-composer="0"])',
    '[data-testid="codex-composer"]','[data-testid="codex-task-input"]',
    'form[data-mode="work" i]', 'form[data-mode="codex" i]',
    '[data-composer-mode="work" i]', '[data-composer-mode="codex" i]'
  ].join(',');
  const chatEditor = 'form[data-chatgpt-composer]:not([data-chatgpt-composer=false]),#prompt-textarea,#mobile-composer-prompt,[data-mobile-composer-prompt]';
  const restrictedEditor = target => {
    if (target.closest(restricted)) return true;
    const form = target.form instanceof HTMLFormElement ? target.form : target.closest('form');
    if (!form) return false;
    if (form.closest(restricted)) return true;
    // The send button can be a sibling of the editor within the same form.
    return [...form.querySelectorAll(restricted)].some(e => visible(e) &&
        !e.closest('aside,nav,article,[data-message-author-role]'));
  };
  function mode(auto, target = null) {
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
    // Direct input belongs to one editor. Shared actions require the entire
    // page to be unambiguous, even when a secondary task panel is open.
    if (target) {
      if (restrictedEditor(target)) return 'blocked';
    } else if ([...document.querySelectorAll(restricted)].some(visible)) {
      // A mixed page may still accept manual input. Keep shared sends blocked.
      if (auto && [...document.querySelectorAll(chatEditor)].some(e=>visible(e) && !restrictedEditor(e))) return 'neutral';
      return 'blocked';
    }
    if (group && selected(group.c)) return 'chat';
    if ([...document.querySelectorAll('form[data-logged-out]:not([data-logged-out=false])')].some(visible)) return 'guest';
    if ([...document.querySelectorAll(chatEditor)].some(visible)) return 'standard';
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
    if (event.type==='keydown' && (event.key!=='Enter' || event.shiftKey ||
        event.isComposing || event.keyCode===229)) return;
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
    if (!deny && (event.type==='submit' || event.type==='keydown' ||
        button?.matches('[type=submit],[data-testid=send-button],#composer-submit-button'))) {
      if (target.closest('#cookie-consent,form[data-auth-provider],[role=search],input[type=search]')) return;
      const source = event.submitter || button || target;
      deny = mode(false, source)==='blocked';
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
  }).observe(document,{subtree:true,childList:true,attributes:true,attributeFilter:['aria-pressed','aria-selected','aria-checked','data-chatgpt-composer','data-mode','data-composer-mode','data-work-composer','data-codex-composer','aria-hidden','hidden']});
  for(const e of ['visibilitychange','pageshow','popstate','DOMContentLoaded'])window.addEventListener(e,refresh,true);
  window.mandooModeCheck=()=>mode(false);
  document.addEventListener('DOMContentLoaded',change,{once:true});
  window.addEventListener('load',change,{once:true});
  refresh();
})();
