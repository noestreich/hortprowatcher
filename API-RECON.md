# HortPRO Eltern-Portal — API-Recon

Stand: 2026-08-23 · Client-Version 1.14.3 · Host `https://elternportal.hortpro.de`
Quelle: öffentliches JS-Bundle `/assets/index-DJZTysh7.js` (Vite/React SPA, MUI, Joi+Zod, Luxon, axios).
**Keine offizielle/dokumentierte API — alles reverse-engineered, kann sich jederzeit ändern.**

## Transport & Auth

- REST/JSON, Envelope: `{"success":true,"data":...}`
- Session über **Cookie** + CSRF: Cookie `XSRF-TOKEN` → Header `X-XSRF-TOKEN` (axios-Default)
- Anonyme Requests bekommen keine Cookies; `GET /api/user/session` → `data:null`
- Response-Header `app-version` / `client-version` (Server vergleicht Client-Version, nur Hinweis-UI)
- MFA optional: `mfa_active`, `mfa_method ∈ {otp-mail, totp, …}`, PIN-Challenge
- Kein Captcha, kein Service Worker, **keine Push-Infrastruktur** (kein FCM/APNs/WebPush)
- Benachrichtigung heute ausschließlich per Mail: `enableMailNotificationsForNewMessages`

## Endpunkte

### App / i18n
| Methode | Pfad | Zweck |
|---|---|---|
| GET | `/api/app` | App-Stammdaten |
| GET | `/api/app/settings` | u.a. Passwort-Policy (min 12, 3 v. 4 Klassen) |
| GET | `/api/app/statics/{key}` | statische Texte, z.B. `changelog` |
| GET | `/api/translations`, `/api/translations/{locale}` | Übersetzungen |

### User / Auth
| Methode | Pfad | Payload / Zweck |
|---|---|---|
| POST | `/api/user/login` | `{email, password}` → User-Objekt |
| GET | `/api/user/logout` | |
| GET | `/api/user/session` | aktuelle Session |
| PUT | `/api/user/session/translation` | `{language}` |
| GET/PUT/DELETE | `/api/user` | Profil lesen/ändern/löschen |
| POST | `/api/user/register` | `{email, firstname, lastname, phone, password, …}` |
| POST | `/api/user/reset` `{email}` · GET `?jwt=` · PUT `{jwt, password}` | Passwort-Reset |
| GET | `/api/user/email-verification/{token}` · `/api/user/verification/{…}` · POST `/api/user/verification/retry` | Mail-Bestätigung |
| POST | `/api/user/authcodeverification` | Zugangscode einlösen → Kind verknüpfen |
| POST/DELETE | `/api/user/mfa/setup` | `{method}` |
| POST | `/api/user/challenge/{id}` | `{pin}` |
| GET | `/api/user/devices` · DELETE `/api/user/devices/{id}` | gemerkte Geräte `{id,name,deviceId,created,updated,current}` |

### Kinder & Inhalte
| Methode | Pfad | Zweck |
|---|---|---|
| GET | `/api/kids` | Liste der Kinder |
| GET | `/api/kids/{id}/messages` (+ `/count`) | Nachrichten/Anträge |
| GET | `/api/kids/{id}/messages/{mid}/replies` | Chat-Verlauf |
| GET | `/api/kids/{id}/messages/{mid}/file/{fid}` | Anhang |
| GET | `/api/kids/{id}/news` (+ `/{nid}/file/{fid}`) | Aushänge/Elterninfos |
| GET | `/api/kids/{id}/events` | Termine/Kalender |
| GET | `/api/kids/{id}/presences` | Anwesenheitszeiten |
| GET | `/api/kids/{id}/votings` (+ `/{vid}/count`) | Umfragen/Abfragen |
| POST | `/api/kids/{id}/votings/{vid}/answer` | `{options:[{id,custom_answer}], comment}` |
| GET | `/api/kids/{id}/accessUsers` | Abholberechtigte `{id, firstname, lastname}` |
| GET | `/api/kids/{id}/meal-plan` | Speiseplan |
| POST | `/api/kids/{id}/meal-plan/order` | Essensbestellung |
| GET | `/api/kids/{id}/meal-plan/order/history/{yyyy-MM-dd}` | Bestellhistorie |

### Query-Parameter der Sammel-Endpunkte (verifiziert)

Antwortformat: `{"success":true,"data":{"count":N,"rows":[…]}}`

```
?start=0&limit=25
&sort=[{"property":"date_start","direction":"DESC"}]
&filter=[{"property":"is_archived","value":false,"operator":"eq","type":"boolean"}]
&query=                     # Volltextsuche bei messages
&mergeIncoming=true         # messages: Ein- und Ausgang zusammenführen
&_dc=<timestamp>            # Cache-Buster, optional
```

Operatoren: `eq`, `gte`, `lte`. Typen: `boolean`, `date`.

## Datenmodelle (aus den Validierungs-Schemas)

**Kid**: `id, shortId, first_name, last_name, kid_group, picture, authcode,`
`allow{presences, events, votings, meal_plan}, votings{countNA},`
`mealPlanner{useWeekend, maxTime (Bestellschluss, Default 07:30), days},`
`institution{id, title, street, zipcode, city, email, phone, settings{…}}`

**Institution.settings**: `enableMessageType{ABSENT_SICK, ABSENT_HOLIDAY, ABSENT_OTHER, DEFAULT, PICKUP, WALKALONE}`,
`allow{WALKALONE_DECIDE_ITSELF, WALKALONE_TAKES_THE_BUS}`, `disableMessages`, `allowData{PRESENCES, EVENTS, VOTINGS}`
→ **Der Funktionsumfang ist pro Einrichtung UND pro Kind konfigurierbar.**

**Message**: `id, version, title, body, from_name, created_at, updated_at, latest_message_date,`
`enable_chat, closing_date, is_read, is_archived, is_incoming, is_answered, done, done_at, done_by,`
`need_signature, has_signature, signature, form_type, form_values, data[], ReplyList[], replyCount,`
`filesCount, files[{id, filename, filemime, filesize}], Voting{id,title}`

**form_values**: `dateRange{dateStart, dateEnd, isDateEnd, permanentPermit}`,
`walkAloneSettings`, `persons[{firstName, lastName}]`, `deleteMealPlanOrders`

**News**: `id, kidId, title, body, icon, color, show_from, created_at, files[]`
**Event**: `id, summary, description, date_start, date_end, is_all_day, is_recurring, color, calendar_id`
**Presence**: `id, date_start, date_end, duration`
**Voting**: `id, title, description, date_start, date_end, closed, done, done_at, enable_comments, Questions[], Answer{}`
  Question: `id, title, type, sort, EventInstance, settings{max_votes_count, enable_custom_answer, custom_field_type ∈ string|number|select|date, custom_field_label, custom_select_values[], min/max, required}`
**MealPlan**: `id, title, description, date, MealPlanContainers[], MealPlanOrder{id, auto_created, Meals[{id, provided}]}`

## Mit echter Session verifiziert (2026-08-23)

**Login-Payload:** `{email, password, keepSession: bool}`
`keepSession:true` → Session gilt **bis zu 8 Wochen** und wird bei jeder Nutzung
wieder auf diesen Zeitraum verlängert. Session-Cookie ist HttpOnly.
Ein `XSRF-TOKEN`-Cookie wird nicht gesetzt → CSRF-Header ist faktisch nicht
erforderlich; GET-only-Clients brauchen ihn ohnehin nicht.

**Anwesenheiten** — das Kernstück für den Watcher:
```json
{"id":"…","date_start":"2026-07-08T08:46:52+02:00",
 "date_end":"2026-07-08T11:25:07+02:00","duration":159}
```
`date_end == null` → Kind ist aktuell da (UI: „Anwesend seit …", grün).
Sobald abgemeldet wird, füllt der Server `date_end` und `duration` (Minuten).
Der Übergang `null → Zeitstempel` ist das Abmelde-Signal.

**`/api/kids/{id}/messages/count`** → `{"inbox":N,"outbox":N}`.
Billigster Endpunkt für „gibt's was Neues"; die Weboberfläche pollt ihn
selbst alle 30 Sekunden.

**Getesteter Account:** ein Kind an einer Berliner Grundschule.
`allow`: presences ✓, events ✓, votings ✓, meal_plan ✗ (keine Essensbestellung).
Alle Nachrichtentypen aktiv, `mfa_active: false`. Welche Funktionen tatsächlich
verfügbar sind, hängt an der Konfiguration der jeweiligen Einrichtung.

**Randnotiz:** `/api/user/devices` liefert zu jedem Gerät das komplette
eingebettete User-Objekt mit (inkl. Feld `mfa_secret`, hier `null`) — mehr
Daten als die Ansicht braucht. Betrifft nur eigene Daten, aber unschön.

## Offen

- [ ] Genaue POST-Payloads für Nachrichten (Krankmeldung, Abholung, Alleingeher) —
      Testaccount hat keine Nachrichten, Felder daher nur aus dem Bundle:
      `{title, body, form_type, form_values, signature?}`
- [ ] Rate-Limits (bislang keine beobachtet)

## iServ

Ebenfalls inoffiziell. Orientiert an [IServAPI](https://github.com/Leo-Aqua/IServAPI) (MIT).

- `GET /iserv/` leitet ohne Sitzung zu `/iserv/auth/login?_target_path=…`.
- Dorthin `POST` mit `_username`, `_password`, `_remember_me` (Formular). Danach
  HTTP- und Meta-Refresh-Weiterleitungen bis zur Startseite.
- `GET /iserv/user/api/notifications` liefert die ungelesenen Benachrichtigungen:
  `{status, data: {lastId, count, notifications: [{id, type, groupTitle, title, message, url, date, published}]}}`.
  Ohne Sitzung: HTTP 401.
- `url` (`/iserv/notification/goto/<id>`) leitet direkt zum Inhalt, etwa zum
  Elternbrief samt Anhängen, und markiert die Benachrichtigung als gelesen.
  Die App ruft sie deshalb nie selbst ab, sondern öffnet sie nur auf Klick.
