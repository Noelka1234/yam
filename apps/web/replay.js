// Presentation only. No listening data leaves the authenticated local server.
const number = (value) => Number(value || 0).toLocaleString()
const shortDate = (date) => date.slice(5).replace('-', '/')
const delta = (current, previous) => {
  const change = current - previous
  return change === 0 ? 'No change' : (change > 0 ? '+' : '−') + count(Math.abs(change))
}
const count = (n) => number(n) + (n === 1 ? ' play' : ' plays')
const dateRange = (from, through) => from === through ? from : from + ' – ' + through
const width = (n, max) => Math.max(0, Math.min(100, n / Math.max(1, max) * 100))

export function replayReport({ report, error, period, esc, cover, tracks, icon }) {
  const header = `<div class="replay-header"><div>
    <p class="replay-kicker">YOUR MUSIC / YOUR LISTENING</p><h1>Yam Replay</h1>
    <p>Look back on the music that found you, and find it again.</p></div>
    <div class="replay-period" role="group" aria-label="Report period">
      ${[7, 30].map(days => `<button class="secondary" data-act="replayPeriod" data-id="${days}" aria-pressed="${period === days}">Last ${days} days</button>`).join('')}
    </div></div>`
  if (error) return `<section class="replay">${header}<article><h2>Replay unavailable</h2><p>${esc(error)}</p><button class="secondary" data-act="replayRefresh">Try again</button></article></section>`
  if (!report) return `<section class="replay">${header}<p role="status">Preparing your listening report…</p></section>`
  const comparison = delta(report.plays, report.previousPlays)
  const metrics = [
    ['Recorded plays', report.plays], ['Different tracks', report.uniqueTracks],
    ['Credited artists', report.uniqueArtists], ['Active days', report.activeDays],
  ]
  const dayMax = Math.max(1, ...report.days.map(d => d.plays))
  const chart = `<div class="replay-days" style="--day-count:${report.days.length}" role="list" aria-label="Recorded plays by UTC date">
    ${report.days.map((d, index) => {
      const label = report.days.length <= 7 || index % 6 === 0 || index === report.days.length - 1
      return `<div class="replay-day" role="listitem" title="${esc(d.date)}: ${count(d.plays)}" aria-label="${esc(d.date)}: ${count(d.plays)}">
        <div class="replay-column"><i style="--bar-height:${width(d.plays, dayMax)}%"></i></div>
        <span aria-hidden="true">${label ? shortDate(d.date) : ''}</span></div>`
    }).join('')}</div>`
  const song = (item, index, forgotten = false) => {
    const track = tracks.get(item.id)
    const playable = !!track && (forgotten || item.available)
    const details = forgotten ? `Last played ${esc(item.lastPlayed)}` : count(item.plays)
    return `<li class="replay-song"><span class="replay-rank">${index + 1}</span>${cover(track)}
      <div class="replay-song-name"><strong>${esc(item.title)}</strong><small>${esc(item.artist)}${playable ? '' : ' · Unavailable'}</small></div>
      <span class="replay-song-detail">${details}</span>
      ${playable ? `<button type="button" class="replay-play" data-act="replayTrack" data-id="${item.id}" aria-label="Play ${esc(item.title)}">${icon('play', 16)}</button>` : ''}</li>`
  }
  const genreMax = Math.max(1, ...report.genres.flatMap(g => [g.plays, g.previousPlays]))
  const genres = report.genres.map(genre => `<li>
    <div class="replay-genre-info"><strong>${esc(genre.name)}</strong><span>${count(genre.plays)} · ${delta(genre.plays, genre.previousPlays)}</span></div>
    <div class="replay-genre-bars" aria-label="Current: ${count(genre.plays)}. Previous: ${count(genre.previousPlays)}.">
      <i class="current" style="--bar-width:${width(genre.plays, genreMax)}%"></i>
      <i class="previous" style="--bar-width:${width(genre.previousPlays, genreMax)}%"></i></div></li>`).join('')
  return `<section class="replay">${header}
    <article class="replay-overview">
      <div class="replay-date"><p>${esc(dateRange(report.from, report.through))} · UTC</p><button class="secondary" data-act="replayRefresh">Refresh</button></div>
      <div class="replay-metrics">${metrics.map(([label, value]) => `<div><b>${number(value)}</b><span>${label}</span></div>`).join('')}</div>
      <p class="replay-comparison"><strong>${comparison}</strong> versus ${esc(dateRange(report.previousFrom, report.previousThrough))}.</p>
      <p>${number(report.finished)} known completed · ${number(report.skipped)} known early skips · ${number(report.unknown)} without a recorded outcome</p>
    </article>
    ${report.plays ? '' : '<article class="replay-empty"><h2>No recorded plays yet in this period</h2><p>Play music while connected to Yam and return here. Your report will reflect actual recorded activity.</p><button class="secondary" data-act="songs">Browse songs</button></article>'}
    <article><h2>Listening rhythm</h2><p>Recorded plays per day. Today is still in progress.</p>${chart}</article>
    <div class="replay-rankings">
      <article><h2>Most played tracks</h2>${report.topTracks.length ? `<ol class="replay-list">${report.topTracks.map((item, index) => song(item, index)).join('')}</ol>` : '<p>No recorded tracks in this period.</p>'}</article>
      <article><h2>Most played artists</h2>${report.topArtists.length ? `<ol class="replay-artist-list">${report.topArtists.map((artist, index) => `<li><span class="replay-rank">${index + 1}</span><strong>${esc(artist.name)}</strong><span>${count(artist.plays)}</span></li>`).join('')}</ol><small>Each credited collaborator receives a play.</small>` : '<p>No recorded artists in this period.</p>'}</article>
    </div>
    <article><h2>Genre trends</h2><p>Compare the most-played genre tags with the preceding period.</p>
      ${genres ? `<div class="replay-legend"><span>Current</span><span>Previous</span></div><ul class="replay-genre-list">${genres}</ul>` : '<p>No genre activity yet.</p>'}</article>
    <article><div class="replay-section-heading"><div><h2>Rediscover your library</h2><p>Previously played songs outside this date range, with known completed plays prioritized.</p></div>
      ${report.rediscover.some(item => tracks.has(item.id)) ? '<button class="primary" data-act="replayRediscover">Play rediscovery</button>' : ''}</div>
      ${report.rediscover.length ? `<ol class="replay-list">${report.rediscover.map((item, index) => song(item, index, true)).join('')}</ol>` : '<p>Nothing to rediscover yet. This uses older listening history, not made-up picks.</p>'}</article>
    <p class="replay-footnote">Private to your profile, computed on your server. Periods include today in UTC and compare with preceding calendar dates. Today is partial. These are timestamped play events, including imported dated history, not minutes listened. Unrecorded offline listening and undated lifetime counts are excluded.</p>
  </section>`
}
