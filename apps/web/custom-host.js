// Served only as the trusted script of /custom-host. This frame is sandboxed by
// both its parent and its response policy. Never insert user text into HTML.
const prefix = `
  'use strict'
  const send = self.postMessage.bind(self)
  self.onmessage = ({ data }) => {
    const result = { css: '', caption: '', title: '' }
    const yam = Object.freeze({
      ...data,
      css(value) { result.css += String(value) + '\\n' },
      caption(value) { result.caption = String(value).slice(0, 100) },
      title(value) { result.title = String(value).slice(0, 150) },
    })
    try {
      function customize(yam) {
`
const suffix = `
      }
      customize(yam)
      send(result)
    } catch (e) {
      send({ error: String(e).slice(0, 300) })
    }
  }`

addEventListener('message', (event) => {
  if (parent === window || event.source !== parent || !event.ports[0]) return
  const port = event.ports[0]
  const { code, snapshot } = event.data
  let worker, timer, url
  function finish(data) {
    clearTimeout(timer)
    worker?.terminate()
    if (url) URL.revokeObjectURL(url)
    port.postMessage(data)
    port.close()
  }
  try {
    url = URL.createObjectURL(new Blob([prefix, code, suffix], { type: 'text/javascript' }))
    worker = new Worker(url)
    worker.onmessage = ({ data }) => finish(data)
    worker.onerror = (error) => {
      error.preventDefault()
      const line = error.lineno - prefix.split('\n').length + 1
      finish({ error: (line > 0 ? 'Line ' + line + ' · ' : '') + (error.message || 'Check your JavaScript') })
    }
    timer = setTimeout(() => finish({ error: 'Script exceeded the one-second limit.' }), 1000)
    worker.postMessage(snapshot)
  } catch {
    finish({ error: 'This browser could not start the script worker.' })
  }
})
