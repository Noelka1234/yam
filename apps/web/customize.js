import { icon } from './icons.js'

const examples = {
  css: `/* The scope is Yam's player and library. */
:scope {
  --accent: #b03919;
  --display: Georgia, serif;
}

.row {
  padding-block: 4px;
}`,
  js: `// Runs again on a song, playback, page or theme change.
if (yam.track) {
  const song = yam.track
  yam.title(song.artist + ' — ' + song.title)
  if (song.bpm) yam.caption(Math.round(song.bpm) + ' BPM')
  if (yam.playing) yam.css('#now b { color: var(--accent) }')
}`,
}

const empty = () => ({ css: '', js: '', enabled: false })
const limit = { css: 32768, js: 16384 }

function read(key) {
  try {
    const saved = JSON.parse(localStorage.getItem(key))
    if (
      typeof saved?.css === 'string' &&
      typeof saved.js === 'string' &&
      saved.css.length <= limit.css &&
      saved.js.length <= limit.js
    )
      return { css: saved.css, js: saved.js, enabled: saved.enabled === true }
  } catch {
    /* Local storage may be unavailable in private browsing. */
  }
  return empty()
}

// Restrict customization to #root. In particular it cannot style the editor,
// the sign-in form (which runs before initialization), or the recovery dialog.
function compile(css) {
  if (!css.trim()) return null
  if (css.length > limit.css) throw Error('Styles exceed the 32,768 character limit.')
  if (/(@import|@font-face|url\s*\(|image-set\s*\(|\\)/i.test(css.replace(/\/\*[\s\S]*?\*\//g, '')))
    throw Error('Use local styles without imports, URLs or escape sequences.')
  if (!window.CSSScopeRule) throw Error('This browser needs an update to support scoped CSS.')
  const sheet = new CSSStyleSheet()
  try {
    sheet.insertRule('@scope (#root) { ' + css.replaceAll(':root', ':scope') + ' }')
    const scope = sheet.cssRules[0]
    if (
      !(scope instanceof CSSScopeRule) ||
      (!scope.cssRules.length && css.replace(/\/\*[\s\S]*?\*\//g, '').trim())
    )
      throw Error()
    for (const rule of scope.cssRules) {
      if (rule instanceof CSSStyleRule && !rule.style.length && !rule.cssRules?.length) throw Error()
    }
  } catch {
    throw Error('Check your CSS selectors, declarations and braces.')
  }
  return sheet
}

function run(code, snapshot) {
  return new Promise((resolve, reject) => {
    const frame = document.createElement('iframe')
    frame.title = 'Yam script sandbox'
    frame.hidden = true
    frame.setAttribute('sandbox', 'allow-scripts')
    const channel = new MessageChannel()
    function done(result) {
      clearTimeout(timer)
      channel.port1.close()
      frame.remove()
      if (typeof result?.error === 'string') reject(Error(result.error.slice(0, 300)))
      else if (['title', 'caption', 'css'].every((key) => typeof result?.[key] === 'string')) resolve(result)
      else reject(Error('Unexpected script result. Use the yam helpers.'))
    }
    const timer = setTimeout(
      () => done({ error: 'Script preview timed out. Check the server connection.' }),
      5000,
    )
    frame.onload = () => frame.contentWindow.postMessage({ code, snapshot }, '*', [channel.port2])
    channel.port1.onmessage = (event) => done(event.data)
    frame.src = '/custom-host'
    document.body.append(frame)
  })
}

export function createCustomizations(profileKey, getSnapshot, notify) {
  const storageKey = 'yam.custom.v1.' + profileKey
  const safe = new URLSearchParams(location.search).has('safe')
  const dialog = document.querySelector('dialog')
  let saved = read(storageKey)
  let current = safe ? empty() : saved
  let applied,
    lastState,
    generation = 0,
    pending,
    lastError
  let previousResult = {}
  function display(result) {
    previousResult = result
    document.title = result.title?.slice(0, 150) || 'Yam'
    const el = document.getElementById('custom-caption')
    if (el) {
      el.textContent = result.caption?.slice(0, 100) || ''
      el.hidden = !el.textContent
    }
  }
  function commit(sheet, result) {
    const sheets = document.adoptedStyleSheets.filter((s) => s !== applied)
    if (sheet) sheets.push(sheet)
    if (sheet || applied) document.adoptedStyleSheets = sheets
    applied = sheet
    display(result)
  }
  async function apply(config, validate = false) {
    const id = ++generation
    clearTimeout(pending)
    const snapshot = getSnapshot()
    const active = config.enabled && (config.js.trim() || config.css.trim())
    const css = active ? config.css : ''
    const plain = compile(css)
    let result = {}
    if (active && config.js.trim()) {
      try {
        result = await run(config.js, snapshot)
      } catch (error) {
        if (id !== generation) return false
        if (!validate) commit(plain, {})
        throw error
      }
    }
    if (id !== generation) return false
    const sheet = result.css ? compile(css + '\n' + result.css) : plain
    current = { ...config }
    lastState = JSON.stringify(snapshot)
    commit(sheet, result)
    lastError = null
    return true
  }
  function refresh() {
    display(previousResult)
    if (!current.enabled || !current.js.trim() || dialog.classList.contains('customize')) return
    if (JSON.stringify(getSnapshot()) === lastState) return
    clearTimeout(pending)
    pending = setTimeout(() => apply(current).catch(warn), 120)
  }
  function warn(error) {
    if (lastError !== error.message) notify('Customization paused. ' + error.message)
    lastError = error.message
    lastState = JSON.stringify(getSnapshot())
  }
  function open() {
    const draft = { ...saved }
    let tab = 'css',
      preview = false,
      accepted = false
    const original = { ...current }
    dialog.classList.add('customize')
    dialog.setAttribute('aria-labelledby', 'custom-title')
    dialog.innerHTML = `<form>
      <div class="heading"><h2 id="custom-title">Custom CSS &amp; JavaScript</h2>
      <button type="button" aria-label="Close" data-act="dismiss">${icon('close')}</button></div>
      <p>Saved for your profile in this browser. Only use code you trust.</p>
      <div class="custom-tabs">
        <button type="button" data-tab="css">CSS</button>
        <button type="button" data-tab="js">JavaScript</button>
        <label><input id="custom-enabled" type="checkbox"> Enabled</label>
      </div>
      <div class="code-field"><pre aria-hidden="true"></pre><textarea aria-label="Custom CSS" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" wrap="off"></textarea></div>
      <div class="code-tools"><button type="button" id="custom-example">Insert example</button><button type="button" id="custom-clear">Clear tab</button><output></output></div>
      <p class="custom-hint"></p>
      <details><summary>Reference &amp; recovery</summary>
      <p>Use <code>:scope</code> for theme variables. Try <code>--accent</code>, <code>--bg</code>, <code>--text</code> or <code>--display</code>. Imports and external assets are disabled.</p>
      <p>Scripts run in a separate worker on song, playback, page and theme changes. Read <code>yam.track</code> (or null), <code>yam.playing</code>, <code>yam.page</code> and <code>yam.theme</code>. Use <code>yam.css(text)</code>, <code>yam.title(text)</code> or <code>yam.caption(text)</code>. No page DOM or network access.</p>
      <p>Open <a href="/?safe=1">safe mode</a> to bypass all saved code. Saving in safe mode re-enables your chosen settings.</p></details>
      <div class="error" role="alert"></div><div class="custom-status" role="status"></div>
      <div class="actions"><button type="button" id="custom-edit">Edit code</button><button type="button" id="custom-reset">Reset both</button>
      <button type="button" class="secondary" id="custom-preview">Preview</button>
      <button class="primary">Save changes</button></div>
      </form>`
    const find = (sel) => dialog.querySelector(sel)
    const area = find('textarea'),
      numbers = find('pre'),
      enabled = find('#custom-enabled')
    const msg = find('.custom-status'),
      error = find('.error')
    const previewButton = find('#custom-preview')
    find('#custom-edit').onclick = () => {
      dialog.classList.remove('peek')
      area.focus()
    }
    enabled.checked = draft.enabled
    function count() {
      find('output').value = area.value.length.toLocaleString() + ' / ' + limit[tab].toLocaleString()
      numbers.textContent = Array.from({ length: area.value.split('\n').length }, (_, i) => i + 1).join('\n')
      numbers.scrollTop = area.scrollTop
    }
    function edit() {
      draft[tab] = area.value
      draft.enabled = enabled.checked
      error.textContent = ''
      msg.textContent = ''
      find('#custom-reset').textContent = 'Reset both'
      if (preview) {
        preview = false
        previewButton.textContent = 'Preview'
        apply(original).catch(warn)
      }
      count()
    }
    function switchTab(next) {
      tab = next
      for (const button of dialog.querySelectorAll('[data-tab]'))
        button.setAttribute('aria-pressed', button.dataset.tab === tab)
      area.value = draft[tab]
      area.maxLength = limit[tab]
      area.placeholder = examples[tab]
      area.setAttribute('aria-label', tab === 'css' ? 'Custom CSS' : 'Custom JavaScript')
      find('.custom-hint').textContent =
        tab === 'css'
          ? 'Styles apply to the library and player. Use :scope for theme variables.'
          : 'Use the yam helpers below. Scripts run for up to one second.'
      count()
    }
    for (const button of dialog.querySelectorAll('[data-tab]'))
      button.onclick = () => switchTab(button.dataset.tab)
    area.oninput = () => {
      if (!draft.css && !draft.js && area.value) enabled.checked = true
      edit()
    }
    area.onscroll = () => (numbers.scrollTop = area.scrollTop)
    enabled.onchange = edit
    find('#custom-example').onclick = () => {
      if (area.value.length + examples[tab].length + 1 > limit[tab]) {
        error.textContent = 'Clear some text before inserting an example.'
        return
      }
      area.value += (area.value ? '\n' : '') + examples[tab]
      enabled.checked = true
      edit()
      area.focus()
    }
    find('#custom-clear').onclick = () => {
      area.value = ''
      edit()
    }
    find('#custom-reset').onclick = (event) => {
      if (event.currentTarget.textContent !== 'Confirm reset') {
        event.currentTarget.textContent = 'Confirm reset'
        msg.textContent = 'Clear CSS and JavaScript? Save changes to keep the reset.'
        return
      }
      Object.assign(draft, empty())
      enabled.checked = false
      switchTab(tab)
      edit()
      msg.textContent = 'Both tabs cleared. Save changes to reset.'
    }
    async function submit(save) {
      error.textContent = ''
      msg.textContent = 'Checking…'
      const form = find('form')
      form.inert = true
      try {
        if (preview && !save) {
          await apply(original, true)
          preview = false
          dialog.classList.remove('peek')
          previewButton.textContent = 'Preview'
          msg.textContent = 'Preview closed.'
          return
        }
        if (!(await apply(draft, true)) || !dialog.open) return
        if (!save) {
          preview = true
          dialog.classList.add('peek')
          previewButton.textContent = 'Undo preview'
          msg.textContent = draft.enabled
            ? 'Preview applied. Changes are unsaved.'
            : 'Previewing with customizations off.'
          return
        }
        if (!draft.css && !draft.js) localStorage.removeItem(storageKey)
        else localStorage.setItem(storageKey, JSON.stringify(draft))
        saved = { ...draft }
        if (safe) history.replaceState(history.state, '', '/')
        accepted = true
        dialog.close()
        notify('Customization saved', true)
      } catch (e) {
        msg.textContent = ''
        error.textContent = e.message
      } finally {
        form.inert = false
      }
    }
    previewButton.onclick = () => submit(false)
    find('form').onsubmit = (event) => {
      event.preventDefault()
      submit(true)
    }
    dialog.onclose = () => {
      dialog.classList.remove('customize', 'peek')
      dialog.removeAttribute('aria-labelledby')
      dialog.onclose = null
      if (!accepted) apply(original).catch(warn)
      else refresh()
    }
    switchTab(tab)
    dialog.showModal()
  }
  if (safe) notify('Safe mode. Custom CSS and JavaScript are off.')
  else apply(saved).catch(warn)
  document.addEventListener('yam:player', refresh)
  return { open, refresh }
}
