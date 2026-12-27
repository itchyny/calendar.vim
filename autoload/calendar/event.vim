" =============================================================================
" Filename: autoload/calendar/event.vim
" Author: itchyny
" License: MIT License
" Last Change: 2023/03/02 22:40:36.
" =============================================================================

let s:save_cpo = &cpo
set cpo&vim

" Event controller.
" This object handles both local and Google Calendar.
function! calendar#event#new() abort
  let self = deepcopy(s:self)
  if calendar#setting#get('google_calendar')
    let self.event_source_name = 'google'
  else
    let self.event_source_name = 'local'
  endif
  let self.event_source = calendar#event#{self.event_source_name}#new()
  return self
endfunction

function! s:compare_dates(left, right) abort
  let left = map(split(a:left, '-'), 'str2nr(v:val)')
  let right = map(split(a:right, '-'), 'str2nr(v:val)')
  return calendar#day#new(left[0], left[1], left[2]).sub(calendar#day#new(right[0], right[1], right[2]))
endfunction

" Offset of the last displayed day from the given day.
function! calendar#event#days_left(event, day) abort
  let end = a:event.endymd
  let offset = calendar#day#new(end[0], end[1], end[2]).sub(a:day)
  return offset - (get(a:event, 'isTimeEvent') && a:event.endhms == [0, 0, 0])
endfunction

" Return ongoing events whose start lies before the first displayed day.
" Event dates from local and Google sources use inclusive endymd for all-day
" events; timed events ending at midnight exclude that final date.
function! calendar#event#ongoing(events, firstday, slots) abort
  let result = []
  if a:slots <= 0
    return result
  endif
  for key in sort(keys(a:events), 's:compare_dates')
    let date = map(split(key, '-'), 'str2nr(v:val)')
    if calendar#day#new(date[0], date[1], date[2]).sub(a:firstday) >= 0
      break
    endif
    for event in a:events[key].events
      if !has_key(event, 'summary') || get(event, 'isHoliday') || get(event, 'isMoon') || get(event, 'isDayNum') || get(event, 'isWeekNum')
        continue
      endif
      if calendar#event#days_left(event, a:firstday) < 0
        continue
      endif
      let ongoing = deepcopy(event)
      let ongoing.viewoffset = len(result) + 1
      let ongoing.rest = ''
      call add(result, ongoing)
      if len(result) == a:slots
        return result
      endif
    endfor
  endfor
  return result
endfunction

let s:self = {}

let s:self.__events = {}
let s:self._holidays = {}
let s:self._updated = 0

function! s:self.updated() dict abort
  if self._updated > 0
    let self._updated -= 1
  endif
  return [self._updated]
endfunction

function! s:self.get_events_one_month(year, month, ...) dict abort
  let events = self.event_source.get_events_one_month(a:year, a:month, a:0 && a:1)
  if self.event_source_name !=# 'google'
    let holiday = self.get_holidays(a:year, a:month)
    for day in keys(holiday)
      if len(holiday[day].events)
        if !has_key(events, day)
          let events[day] = { 'events': [] }
        endif
        let events[day].hasHoliday = 1
        call extend(events[day].events, holiday[day].events)
        let events[day].holiday = holiday[day].events[-1].summary
      endif
    endfor
  endif
  return events
endfunction

function! s:self.clear_cache() dict abort
  let self.__events = {}
  let self._holidays = {}
  let self._updated = 10
  call self.event_source.clear_cache()
endfunction

function! s:self.get_events(year, month) dict abort
  let key = a:year . '-' . a:month
  if self._updated > 0
    let self._updated -= 1
  endif
  if has_key(self.__events, key) && (!calendar#setting#get('google_calendar') || get(g:, 'calendar_google_event_download', 1) <= 0) && !self._updated
    return self.__events[key]
  endif
  let events = {}
  let month = calendar#day#new(a:year, a:month, 1).month()
  for m in [month.add(-1), month, month.add(1)]
    for [ymd, evts] in items(self.get_events_one_month(m.get_year(), m.get_month(), 1))
      if has_key(events, ymd)
        let events[ymd].events = extend(copy(events[ymd].events),
              \ filter(copy(evts.events), 'index(map(copy(events[ymd].events), "v:val.id"), v:val.id) < 0'))
      else
        let events[ymd] = evts
      endif
    endfor
  endfor
  let self.__events[key] = events
  return self.__events[key]
endfunction

function! s:self.get_holidays(year, month) dict abort
  let key = a:year . '-' . a:month
  if has_key(self._holidays, key) && (!calendar#setting#get('google_calendar') || get(g:, 'calendar_google_event_download', 1) <= 0)
    return self._holidays[key]
  endif
  let self._holidays[key] = calendar#google#calendar#getHolidays(a:year, a:month)
  return self._holidays[key]
endfunction

function! s:self.update(calendarId, eventId, title, year, month, ...) dict abort
  let self._updated = 10
  return self.event_source.update(a:calendarId, a:eventId, a:title, a:year, a:month, a:0 ? a:1 : {})
endfunction

function! s:self.insert(calendarId, title, start, end, year, month, ...) dict abort
  let self._updated = 10
  return self.event_source.insert(a:calendarId, a:title, a:start, a:end, a:year, a:month, a:0 ? a:1 : {})
endfunction

function! s:self.move(calendarId, eventId, destination, year, month) dict abort
  let self._updated = 10
  return self.event_source.move(a:calendarId, a:eventId, a:destination, a:year, a:month)
endfunction

function! s:self.delete(calendarId, eventId, year, month) dict abort
  let self._updated = 10
  return self.event_source.delete(a:calendarId, a:eventId, a:year, a:month)
endfunction

function! s:self.createCalendar() dict abort
  let self._updated = 10
  return self.event_source.createCalendar()
endfunction

function! s:self.calendarList() dict abort
  return self.event_source.calendarList()
endfunction

function! s:self.calendarCandidates() dict abort
  let calendars = self.event_source.calendarList()
  let calendar_candidates = calendar#setting#get('calendar_candidates')
  if type(calendar_candidates) ==# type('') || type(calendar_candidates) ==# type([])
    let cs = []
    for pattern in type(calendar_candidates) ==# type('') ?
          \ split(calendar_candidates, ', *') : calendar_candidates
      for c in calendars
        if c.summary =~# pattern
          call add(cs, c)
        endif
      endfor
    endfor
    let calendars = cs
  endif
  return calendars
endfunction

let &cpo = s:save_cpo
unlet s:save_cpo
