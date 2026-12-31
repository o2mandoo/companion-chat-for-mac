// Isolated WebKit world. Do not inspect messages, account identifiers or private requests.
(() => {
  'use strict';
  if (self !== top || location.origin !== 'https://chatgpt.com') return;
  const tell = key => window.webkit.messageHandlers.mandooMode.postMessage(key);
  const visible = e => !!e && !e.closest('[hidden],[aria-hidden=true],[inert]') &&
    (e.checkVisibility ? e.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}) :
      e.getClientRects().length > 0 && getComputedStyle(e).visibility === 'visible');
  const label = e => (e.getAttribute('aria-label') || e.textContent || '').trim().toLowerCase();
  const work = /^(work|codex|업무|작업|워크|코덱스)(?:$|\s|[(:])/i;
  const chat = /^(chat|채팅|챗|대화|일반 채팅|채팅 모드|chat mode)$/i;
  const denyURL = u => /^\/(?:work|codex|tasks|workspace-agents|agent)(?:\/|$)/i.test(u.pathname) ||
    [...u.searchParams].some(([k,v])=>/^(mode|surface|intent|tool)$/i.test(k) && /^(work|codex|agent)$/i.test(v));
  const selected=e=>['aria-pressed','aria-selected','aria-checked'].some(key=>e.getAttribute(key)==='true') ||
                     ['active','checked'].includes(e.dataset.state);
  const seen=new WeakSet();
  const picker = '[role=group][aria-label],[role=tablist],[data-testid=mode-switcher]';
  const choice = 'button,[role=tab],[role=radio]';
  const outside = 'aside,nav,article,[data-message-author-role]';
  let last;
  function pair() {
    for(const g of document.querySelectorAll(picker)) {
      if(g.closest(outside)) continue;
      const group = g.querySelectorAll(choice);
      let c,w;
      for (const button of group) {
        const text = label(button);
        if (!c && chat.test(text) && visible(button)) c=button;
        if (!w && work.test(text) && visible(button)) w=button;
        if (c && w) {
          if (visible(g)) return {c,w};
          break;
        }
      }
    }
  }
  // The thread finder attribute also appears on ordinary Chat forms. An
  // absent Chat attribute or a different editor elsewhere is not a mode switch.
  const explicitRestriction = [
    '[data-codex-composer]:not([data-codex-composer="false" i],[data-codex-composer="0"])',
    '[data-work-composer]:not([data-work-composer="false" i],[data-work-composer="0"])',
    '[data-testid="codex-composer"]','[data-testid="codex-task-input"]',
    ':is(form,textarea,[role=textbox],[contenteditable=true],.ProseMirror):is([data-mode="work" i],[data-mode="codex" i])',
    '[data-composer-mode="codex" i]'
  ].join(',');
  const workHint = '[data-composer-mode="work" i]';
  const restricted = [explicitRestriction,workHint].join(',');
  const chatEditor = [
    'form[data-chatgpt-composer]:not([data-chatgpt-composer=false])',
    '#prompt-textarea','#mobile-composer-prompt','[data-mobile-composer-prompt]',
    'form[data-thread-find-composer="true"] .ProseMirror[contenteditable="true"][role="textbox"]'
  ].join(',');
  // The Chat home screen also offers Work suggestions. Their decorations
  // may be nested in the button or placed immediately beside it.
  const controls='input,textarea,form,[contenteditable="true"],[contenteditable="plaintext-only"],[role="textbox"],.ProseMirror,[data-testid="send-button"],#composer-submit-button';
  function standaloneSuggestion(el) {
    if (!el.matches(workHint) || el.matches(explicitRestriction) ||
        el.closest(controls) || el.querySelector(controls) || selected(el)) return false;
    let button=el.closest('button,[role="button"]');
    if (!button && el.tagName==='DIV' && el.parentElement?.childElementCount===2 &&
        el.previousElementSibling?.matches('button[data-composer-mode="work" i][data-state="closed"]')) {
      button=el.previousElementSibling;
    }
    return !!button && !button.form && !button.closest('form,[form]') &&
      !selected(button) && !button.closest(controls) && !button.querySelector(controls);
  }
  const guest = 'form[data-logged-out]:not([data-logged-out=false])';
  const restrictedEditor = target => {
    if (target.closest(restricted)) return true;
    const form = target.form instanceof HTMLFormElement ? target.form : target.closest('form');
    if (!form) return false;
    if (form.closest(restricted)) return true;
    // The send button can be a sibling of the editor within the same form.
    return [...form.querySelectorAll(restricted)].some(e => !e.closest(outside) && visible(e));
  };
  function mode(auto, target = null) {
    if (denyURL(new URL(location.href))) return 'blocked';
    if (/^\/(auth|login|signup|api\/auth|verify)\b/.test(location.pathname)) return 'auth';
    const group=pair();
    if (group && selected(group.w)) {
      if (auto && location.pathname==='/' && !seen.has(group.c) && !group.c.disabled) {
        seen.add(group.c);
        setTimeout(()=>{
          if (group.c.isConnected && group.w.isConnected && selected(group.w) &&
              location.pathname==='/' && !denyURL(new URL(location.href)) && visible(group.c) && visible(group.w)) {
            group.c.click();
            if (timer === undefined) timer=setTimeout(change,0);
          }
        },0);
      }
      return 'blocked';
    }
    // Direct input belongs to one editor. Shared actions require the entire
    // page to be unambiguous, even when a secondary task panel is open.
    // A direct event only needs the gate for its own form, not the page's UI label.
    if (target) return restrictedEditor(target) ? 'blocked' : 'allowed';
    if ([...document.querySelectorAll(restricted)].some(e=>!standaloneSuggestion(e) && visible(e))) {
      // A mixed page may still accept manual input. Keep shared sends blocked.
      if (auto && [...document.querySelectorAll(chatEditor)].some(e=>visible(e) && !restrictedEditor(e))) return 'neutral';
      return 'blocked';
    }
    if (group && selected(group.c)) return 'chat';
    if ([...document.querySelectorAll(guest)].some(visible)) return 'guest';
    if ([...document.querySelectorAll(chatEditor)].some(visible)) return 'standard';
    return 'neutral';
  }
  let timer;
  function change() {
    timer=undefined;
    const now=mode(true);
    if(now!==last) { last=now; tell(now); }
  }
  function refresh() {
    if (timer === undefined && !document.hidden) timer=setTimeout(change,40);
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
      const text=label(button);
      if (button.closest(picker) && (chat.test(text) || work.test(text))) {
        const group=pair();
        if (button===group?.c) return;
        deny=deny || button===group?.w;
      }
      deny=deny || /^(switch to work|open in codex|work로 전환|codex로 전환|코덱스로 전환)$/i.test(text);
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
  // Observe only structural changes. Never measure layout or inspect edited text here.
  const ignore = 'article,[data-message-author-role],[data-message-id],[data-turn],[role=log],textarea,[contenteditable=true],[contenteditable=plaintext-only],.ProseMirror';
  const markers = [chatEditor,restricted,guest].join(',');
  const eitherMode = button => {
    const text = label(button);
    return chat.test(text) || work.test(text);
  };
  function hasModeChoice(el) {
    if (el.matches(choice) && eitherMode(el)) return true;
    return el.childElementCount > 0 && Array.prototype.some.call(el.querySelectorAll(choice),eitherMode);
  }
  function containsMarker(el) {
    if (el.matches(markers)) return true;
    if (!el.childElementCount || el.matches(ignore)) return false;
    if (el.querySelector(markers)) return true;
    if (el.matches(picker) && hasModeChoice(el)) return true;
    return Array.prototype.some.call(el.querySelectorAll(picker),hasModeChoice);
  }
  function relevant(record) {
    const el = record.target;
    if (record.type === 'attributes') {
      // Rendering a controlled input can write the same flags on every edit.
      // Only a changed flag can require a new mode decision.
      if (record.oldValue === el.getAttribute(record.attributeName)) return false;
      // A mode flag can be on the editor itself, including when the flag is removed.
      if (el.parentElement?.closest(ignore)) return false;
      switch (record.attributeName) {
        case 'aria-pressed': case 'aria-selected': case 'aria-checked': case 'data-state':
          return el.matches(choice) && !!el.closest(picker) && eitherMode(el);
        case 'aria-hidden': case 'inert': case 'hidden':
          return containsMarker(el) || (el.matches(choice) && !!el.closest(picker) && eitherMode(el));
        case 'data-mode': case 'data-logged-out':
          return el.matches('form,textarea,[role=textbox],[contenteditable=true],.ProseMirror');
        default:
          return true;
      }
    }
    if (el.closest?.(ignore)) return false;
    const inPicker = el.closest?.(picker) && !el.closest(outside);
    if (inPicker && el.matches(choice) && eitherMode(el)) return true;
    for (const nodes of [record.addedNodes, record.removedNodes]) {
      for (const node of nodes) {
        if (node.nodeType === Node.ELEMENT_NODE &&
            (containsMarker(node) || (inPicker && hasModeChoice(node)))) return true;
      }
    }
    return false;
  }
  function start() {
    new MutationObserver(records=>{
      if (timer === undefined && !document.hidden && records.some(relevant)) refresh();
    }).observe(document,{subtree:true,childList:true,attributes:true,attributeOldValue:true,attributeFilter:[
      'aria-pressed','aria-selected','aria-checked','data-state','data-chatgpt-composer',
      'data-mode','data-composer-mode','data-work-composer','data-codex-composer',
      'data-mobile-composer-prompt','data-thread-find-composer','data-logged-out','aria-hidden','hidden','inert'
    ]});
    change();
  }
  document.addEventListener('visibilitychange',refresh);
  window.addEventListener('pageshow',e=>{if(e.persisted)refresh()});
  window.addEventListener('popstate',refresh);
  window.mandooModeCheck=()=>mode(false);
  if (document.readyState==='loading') document.addEventListener('DOMContentLoaded',start,{once:true});
  else start();
})();
