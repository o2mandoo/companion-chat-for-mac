// WKContentWorld.defaultClient. Only the explicit send operation may click a button.
(() => {
  'use strict';
  // Both hostnames are accepted only for these two built-in, draft-only presets.
  const draftHosts = new Map([
    ['kimi.com', 'kimi.com'], ['www.kimi.com', 'kimi.com'],
    ['perplexity.ai', 'perplexity.ai'], ['www.perplexity.ai', 'perplexity.ai']
  ]);
  const routes = new Map([
    ['kimi.com', /^\/(?:chat\/[\w-]+\/?)?$/],
    ['perplexity.ai', /^\/(?:search\/[\w.-]+\/?)?$/],
    ['chatgpt.com', /^\/(?:c\/[\w-]+\/?)?$/],
    ['gena.kr', /^\/chat\/$/],
    ['claude.ai', /^\/(?:new|chat\/[\w-]+)\/?$/],
    ['gemini.google.com', /^\/(?:u\/\d+\/)?app(?:\/[\w-]+)?\/?$/],
    ['grok.com', /^\/(?:(?:c|chat)\/[\w-]+\/?|chat\/?)?$/]
  ]);
  const blocked = [
    'dialog[open]', '[role="dialog"]', '[aria-modal="true"]', '[role="alertdialog"]',
    '[role="menu"]',  'input[type="password"]',
    'input[autocomplete="username"]', 'input[autocomplete="one-time-code"]',
    'input[type="email"]', 'form[action*="login" i]', 'form[action*="signin" i]'
  ].join(',');
  const exclusions = [
    'aside', 'nav', 'article', '[role="log"]', '[role="article"]',
    '[data-message-id]', '[data-message-author-role]', '[data-turn]', 'user-query',
    'model-response', '[data-testid^="conversation-turn-"]', '[role="search"]',
    'form[role="search"]', '[aria-readonly="true"]', '[aria-disabled="true"]',
    '[data-work-side-chat]', '[data-testid="user-message"]', '[data-testid="assistant-message"]',
    '[data-testid="chat-message"]', '[data-testid="artifact-panel"]', '.monaco-editor', '.cm-editor'
  ].join(',');
  const pending = [
    '[data-testid="stop-button"]', '[data-testid="stop-generating"]', '[data-testid="stop-response"]',
    'button[aria-label^="Stop generating" i]', 'button[aria-label^="Stop response" i]',
    'button[aria-label="Stop" i]', 'button[aria-label="중지"]', 'button[aria-label="중지 버튼"]',
    'button[aria-label*="답변 중지"]', 'button[aria-label*="응답 중지"]',
    'button[aria-label*="생성 중지"]', 'button.stop-button'
  ].join(',');
  const selectors = {
    'kimi.com': [
      '.chat-input-editor[contenteditable="true"]',
      '.chat-input-editor [contenteditable="true"]',
      '.chat-input textarea[placeholder*="Kimi" i]',
      'main [data-testid="chat-input"][contenteditable="true"]'
    ].join(','),
    'perplexity.ai': [
      '#ask-input[contenteditable="true"][role="textbox"]',
      '#ask-input[contenteditable="true"][data-lexical-editor="true"]',
      '#ask-input [contenteditable="true"][role="textbox"]',
      'textarea#ask-input',
      'main [data-lexical-editor="true"][role="textbox"][contenteditable="true"]'
    ].join(','),
    'gena.kr': 'form textarea[aria-label="메시지 입력"]',
    'chatgpt.com': [
      '#prompt-textarea', '#mobile-composer-prompt', '[data-mobile-composer-prompt]',
      'form[data-chatgpt-composer] .ProseMirror', 'form[data-chatgpt-composer] textarea',
      'form[data-chatgpt-composer] [contenteditable="true"]',
      'form[data-thread-find-composer="true"] .ProseMirror[contenteditable="true"][role="textbox"]'
    ].join(','),
    'claude.ai': [
      '[data-testid="chat-input"]', '[data-testid="chat-input"] [contenteditable="true"]',
      '[data-testid="chat-input"] textarea', '[data-testid="chat-input-container"] .ProseMirror',
      'fieldset .ProseMirror[contenteditable="true"]',
      'main [role="textbox"][contenteditable="true"][aria-label*="Claude" i]',
      'main textarea[placeholder*="Claude" i]'
    ].join(','),
    codex: [
      '[data-codex-composer]', '[data-codex-composer] textarea',
      '[data-codex-composer] [contenteditable="true"]',
      '[data-testid="codex-composer"]', '[data-testid="codex-composer"] textarea',
      '[data-testid="codex-composer"] [contenteditable="true"]',
      '[data-testid="codex-task-input"]', 'main form textarea[placeholder]',
      'main form .ProseMirror[contenteditable="true"]'
    ].join(','),
    'gemini.google.com': 'rich-textarea [contenteditable="true"], .input-area .ql-editor[contenteditable="true"], .input-area textarea, [role="textbox"][aria-label*="Gemini" i]',
    'grok.com': '[role="textbox"][contenteditable="true"][aria-label*="Grok" i], .query-bar textarea, .query-bar [contenteditable="true"], [data-testid="grok-composer"] textarea, [data-testid="grok-composer"] [contenteditable="true"], [data-testid="chat-input"], main .tiptap.ProseMirror[contenteditable="true"], main textarea[placeholder], textarea[placeholder*="Grok" i], textarea[placeholder*="Ask anything" i], textarea[placeholder*="무엇이든"]'
  };

  // ChatGPT and the Codex task editor share an origin, but never share selectors.
  function provider() {
    if (location.hostname === 'chatgpt.com' && /^\/codex\/?$/.test(location.pathname)) return 'codex';
    const host = draftHosts.get(location.hostname) || location.hostname;
    return routes.get(host)?.test(location.pathname) ? host : null;
  }
  function supported(service) {
    if (!service || window !== window.top || location.protocol !== 'https:' || location.port) return false;
    if (/^https:\/\/[^/]*@/i.test(location.href)) return false;
    if ((service === 'codex' || draftHosts.has(service)) && (location.search || location.hash)) return false;
    if (service === 'gena.kr') {
      const params = [...new URLSearchParams(location.search)];
      return !location.hash && (!params.length || (params.length === 1 &&
        params[0][0] === 'session_id' && !!params[0][1].trim()));
    }
    if (location.hash && !/^#(?:message-[\w-]+)?$/.test(location.hash)) return false;
    for (const [name, value] of new URLSearchParams(location.search)) {
      if (/^(mode|surface)$/i.test(name) && value === 'chat') continue;
      if (/^(mode|surface|model|q|prompt|tool|hints?|action|intent|agent|project|workspace|code|token|access_token|redirect_uri|login_hint|password)$/i.test(name)) return false;
    }
    return true;
  }

  function visible(el) {
    if (!el.isConnected || el.closest('[hidden], [inert], [aria-hidden="true"]')) return false;
    if (el.checkVisibility && !el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true})) return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0 && rect.bottom > 0 && rect.right > 0 &&
      rect.top < innerHeight && rect.left < innerWidth && getComputedStyle(el).visibility === 'visible';
  }

  const textarea = el => el instanceof HTMLTextAreaElement;
  const occupied = el => textarea(el) ? el.value.length > 0 :
    el.textContent.length > 0 || !!el.querySelector('img,video,audio,[contenteditable="false"],[data-mention]');
  const codexScope = '[data-codex-composer]:not([data-codex-composer="false" i],[data-codex-composer="0"]), [data-testid="codex-composer"], [data-testid="codex-task-input"]';
  function codexTask(el) {
    if (el.closest('[data-chatgpt-composer], [data-mobile-composer-prompt]')) return false;
    if (el.closest(codexScope)) return true;
    const hint = el.getAttribute('placeholder') || el.getAttribute('aria-label') ||
      el.getAttribute('data-placeholder') || el.querySelector('p[data-placeholder]')?.getAttribute('data-placeholder') || '';
    return /^(?:describe (?:a|your|the) task\b|ask codex\b|what should we code\b|codex에(?:게)?\s*(?:작업|요청|질문)|작업을\s*설명)/i.test(hint.trim());
  }
  function inspect() {
    const service = provider();
    if (!supported(service)) return {state:'unsupported'};
    if (service === 'chatgpt.com' && window.mandooModeCheck?.() === 'blocked') return {state:'blocked'};
    if ([...document.querySelectorAll(blocked + ',' + pending)].some(visible)) return {state:'busy'};
    if (draftHosts.has(service) && [...document.querySelectorAll(auth)].some(visible)) return {state:'busy'};
    const inputs = [...document.querySelectorAll(selectors[service])].filter(el => {
      if (!(textarea(el) || (el.isContentEditable && el.hasAttribute('contenteditable'))) ||
          !visible(el) || el.closest(exclusions)) return false;
      if (service === 'codex' ? !codexTask(el) : el.closest(codexScope)) return false;
      const form = el.closest('form');
      if (form?.querySelector('input[type="password"],input[type="email"],input[autocomplete="username"]')) return false;
      if (draftHosts.has(service)) {
        if (el.closest('[data-workspace-id],[data-project-id],[data-work-composer],[data-mode="work"],[data-mode="agent"],[data-mode="research"]')) return false;
        if (form?.querySelector('input:not([type="hidden"],[type="file"],[type="submit"],[type="button"]), select')) return false;
        if (form?.hasAttribute('action') && form.action !== location.href) return false;
      }
      if (location.hostname === 'grok.com' && textarea(el) &&
          !el.closest('.query-bar,[data-testid="grok-composer"]') &&
          !el.matches('[data-testid="chat-input"]') &&
          !/grok|ask (?:a question|anything)|what (?:do you|would you)|무엇이든|물어보|질문해/i.test(el.placeholder)) return false;
      return true;
    });
    if (inputs.length !== 1) return {state:'missing'};
    const el = inputs[0], active = document.activeElement;
    if (el.matches(':disabled,[readonly]') || el.closest('[aria-busy="true"]') ||
        getComputedStyle(el).pointerEvents === 'none') return {state:'busy'};
    if (active && active !== document.body && active !== document.documentElement &&
        !el.contains(active) && (active.isContentEditable ||
        active.matches('input,textarea,select,iframe,[role="textbox"],[role="searchbox"],[role="combobox"]'))) {
      return {state:'busy'};
    }
    return {state:occupied(el) ? 'draft' : 'empty', el, service};
  }

  function activate(el) {
    if (!el.contains(document.activeElement)) el.focus({preventScroll:true});
    return el.isConnected && el.contains(document.activeElement);
  }

  // Restrict the action to the editor's own composer. Never search the whole page for a send button.
  const hosts = {
    'gena.kr': 'form',
    'chatgpt.com': 'form, [data-testid="composer"]',
    'gemini.google.com': 'form, input-area, .input-area-container, .input-area',
    'grok.com': 'form, .query-bar, [data-testid="grok-composer"]',
    'claude.ai': 'form, fieldset, [data-testid="chat-input-container"]'
  };
  const extraContent = [
    '[data-composer-attachment-pill]', '[data-attachment-id]', '[data-file-id]',
    '[data-testid*="attachment-pill"]', '[data-testid*="attachment-preview"]',
    '[data-testid*="file-preview"]', '[data-testid*="file-chip"]', '[data-testid*="attachment-card"]',
    '[data-testid*="remove-file"]', '[data-testid*="remove-attachment"]', 'file-preview', 'attachment-chip',
    '[aria-label^="Remove attachment" i]', '[aria-label^="Remove file" i]', '[aria-label^="Remove image" i]',
    '[aria-label*="첨부파일 삭제"]', '[aria-label*="첨부 파일 삭제"]', '[aria-label*="이미지 삭제"]',
    '[data-mention]', '[contenteditable="false"][role="link"]', '[role="progressbar"]',
    'img[src^="blob:"]', 'video', 'audio', '[data-work-composer]:not([data-work-composer="false" i],[data-work-composer="0"])', codexScope
  ].join(',');
  const auth = [
    'form[data-logged-out]:not([data-logged-out="false"])', 'form[data-auth-provider]',
    '[data-testid="login-button"]', '[data-testid="sign-in-button"]', '[data-testid="signup-button"]',
    'a[href^="/login"]', 'a[href^="/auth/login"]', 'a[href^="https://accounts.google.com/ServiceLogin"]',
    'button[aria-label="Sign in" i]', 'button[aria-label="Log in" i]', 'button[aria-label="로그인"]'
  ].join(',');
  function mode(service) {
    if (service !== 'chatgpt.com') return service;
    const value = window.mandooModeCheck?.();
    return value === 'chat' || value === 'standard' ? value : null;
  }
  function unsafe(scope, el) {
    if ([...document.querySelectorAll(auth)].some(visible)) return true;
    if ([...document.querySelectorAll('input[type="file"]')].some(input => input.files?.length)) return true;
    const root = el.closest('form') || scope;
    if (!root) return false;
    if (root.querySelector(extraContent) || root.closest('[aria-busy="true"]')) return true;
    if (root.querySelector('[contenteditable="true"] [contenteditable="false"]')) return true;
    return [...root.querySelectorAll('textarea, [contenteditable="true"]')].some(other =>
      other !== el && !el.contains(other) && visible(other));
  }
  const sendLabel = /^(?:send(?: message| prompt)?|(?:메시지|프롬프트|질문)?\s*(?:보내기|전송))$/i;
  function matchesSend(button, service) {
    if (service === 'gena.kr') return button.matches('[data-ux-target="send"], [aria-label="전송 버튼"]');
    const label = (button.getAttribute('aria-label') || button.title || button.innerText || '').trim();
    if (sendLabel.test(label)) return true;
    if (service === 'grok.com' && /^(?:submit(?: message| prompt)?|제출)$/i.test(label)) return true;
    if (label) return false;
    if (service === 'chatgpt.com') return button.matches('[data-testid="send-button"]');
    if (service === 'claude.ai') return button.matches('[data-testid="send-message-button"]');
    return false;
  }
  function buttonFor(scope, el, service) {
    const candidates = [...scope.querySelectorAll('button')].filter(button =>
      visible(button) && !el.contains(button) && !button.closest(exclusions) && matchesSend(button, service));
    if (candidates.length !== 1) return null;
    const button = candidates[0];
    if (button.matches(':disabled,[aria-disabled="true"],[formaction],[formtarget],[type="reset"]') ||
        button.closest('[aria-busy="true"],a[href]') || getComputedStyle(button).pointerEvents === 'none') return null;
    if (button.form && button.form !== el.closest('form')) return null;
    if (button.form && (button.form.hasAttribute('target') ||
        (button.form.hasAttribute('action') && button.form.action !== location.href))) return null;
    const rect = button.getBoundingClientRect();
    const hit = document.elementFromPoint(rect.left + rect.width/2, rect.top + rect.height/2);
    return hit && button.contains(hit) ? button : null;
  }

  let sending = false;
  async function send(text, expectedService) {
    if (sending) return 'busy';
    if (!supported(provider())) return 'unsupported';
    if (provider() !== (draftHosts.get(expectedService) || expectedService)) return 'blocked';
    if (expectedService === 'codex' || draftHosts.has(expectedService)) return 'manual';
    if (typeof text !== 'string' || !text.trim()) return 'failed';
    sending = true;
    const cancel = new AbortController();
    let placed = false;
    try {
      const initial = inspect();
      if (initial.state !== 'empty') return initial.state;
      const {el, service} = initial, url = location.href;
      const scope = el.closest(hosts[service]), originalMode = mode(service);
      if (!originalMode || unsafe(scope, el)) return 'blocked';
      const unchanged = () => !cancel.signal.aborted && location.href === url &&
        provider() === service && mode(service) === originalMode &&
        el.isConnected && el.closest(hosts[service]) === scope && !unsafe(scope, el);
      const result = window.mandooDraft.fill(text, unchanged);
      if (result !== 'filled') return result;
      placed = true;
      if (!scope) return 'review';
      // A user edit, navigation, or another UI action cancels the pending click.
      for (const name of ['beforeinput', 'input', 'change', 'keydown', 'pointerdown',
                          'pagehide', 'popstate', 'hashchange', 'visibilitychange']) {
        window.addEventListener(name, () => cancel.abort(), {capture:true, signal:cancel.signal});
      }
      // Wait briefly for controlled inputs to commit and enable the send control.
      // Require the same unambiguous button across two independent checks.
      let previous = null;
      for (const delay of [90, 110, 160, 240]) {
        await new Promise(done => setTimeout(done, delay));
        const current = inspect();
        if (!unchanged() || current.state !== 'draft' || current.el !== el ||
            (textarea(el) ? el.value : el.innerText) !== text) return 'review';
        const button = buttonFor(scope, el, service);
        if (button && button === previous) {
          button.click();
          return 'clicked';
        }
        previous = button;
      }
      return 'review';
    } catch { return placed ? 'review' : 'failed'; }
    finally { cancel.abort(); sending = false; }
  }

  window.mandooDraft = Object.freeze({
    send,
    focus() {
      try {
        const {el} = inspect();
        return !!el && activate(el);
      } catch { return false; }
    },
    status() {
      try { return inspect().state; } catch { return 'missing'; }
    },
    fill(text, beforeInsert = null) {
      try {
        if (typeof text !== 'string' || !text.trim()) return 'failed';
        const {el, state, service} = inspect(), initialURL = location.href;
        if (state !== 'empty') return state;
        if (!activate(el)) return 'busy';
        // Focus can cause a SPA to replace the editor or restore an earlier draft.
        const now = inspect();
        if (now.state !== 'empty') return now.state;
        if (now.el !== el || now.service !== service || location.href !== initialURL ||
            !el.contains(document.activeElement)) return 'busy';
        if (beforeInsert && !beforeInsert()) return 'blocked';
        if (textarea(el)) {
          if (el.maxLength >= 0 && text.length > el.maxLength) return 'failed';
          const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
          setter.call(el, text);
          el.dispatchEvent(new InputEvent('input', {bubbles:true, composed:true, inputType:'insertText', data:text}));
        } else {
          // Use WebKit editing so the site's rich-text editor receives a normal edit.
          const range = document.createRange();
          const blankBreak = el.querySelector(':scope > p:only-child > br:only-child, :scope > br:only-child');
          range.selectNodeContents(el.querySelector('p') || el);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
          // WebKit changes straight quotes during insertText. Build inert markup only from text
          // nodes so code, spaces and punctuation remain intact, even for literal HTML.
          const buffer = document.createElement('span');
          for (const [index, line] of text.split('\n').entries()) {
            if (index) buffer.appendChild(document.createElement('br'));
            buffer.appendChild(document.createTextNode(line));
          }
          if (!document.execCommand('insertHTML', false, buffer.innerHTML)) return 'failed';
          // A pre-existing editor placeholder is not a newline in the user's question.
          if (blankBreak && !text.endsWith('\n') && el.innerText===text+'\n') {
            const tail=el.querySelector(':scope > p:only-child > br:last-child, :scope > br:last-child');
            if (tail && tail===blankBreak) {
              tail.remove();
              el.dispatchEvent(new InputEvent('input', {bubbles:true,composed:true,inputType:'deleteContentBackward'}));
            }
          }
        }
        return el.isConnected && occupied(el) ? 'filled' : 'failed';
      } catch { return 'failed'; }
    }
  });
})();
