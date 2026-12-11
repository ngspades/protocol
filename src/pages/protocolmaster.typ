#import "../template.typ": *

This page documents the server lists a client reads and a server announces
itself to: the classic 0.75 master over ENet, and our HTTP master — a list
only, which relays nothing and never sees a WebRTC offer. A browser joins a
listed server by WebRTC direct from its list row, and a friend joins a hosted
match by its room code over public relays (Atyha); neither goes through the
master. The implementations are #link(u-master)[github.com/ngspades/master-server]
(the master) and #link(u-ngnet)[github.com/ngspades/ngnet] (the announce and
list client our servers and clients use; its manual is
#link(u-ngnet-manual)[ngspades.github.io/ngnet]).

= Connection <protocolmaster:connection>

== Classic Master (0.75) <protocolmaster:classic-master-075>

The classic master is an ENet server. Connect like a game server, with connect
data `31`:

#table(
  columns: (auto, 1fr),
  table.header([Number], [Meaning]),
  [31], [the classic master protocol],
)

Send the request to `master.buildandshoot.com` on port `32886`, with ENet 1.3
and the range coder.

== Our Master (HTTP) <protocolmaster:our-master-http>

Everything is plain HTTPS and JSON. Every response carries
`Access-Control-Allow-Origin: *`, so a page can call it.

```
https://master.shootanddestroy.obex.pw
```

A server announces itself over IPv4 and IPv6 separately\; a client reads the
list and joins either. The master is a list only — it never sees a WebRTC
offer: a browser reads the server's row (`webrtc_port`, `dtls_fingerprint`,
`ice_servers`) and builds the server's SDP answer itself, then connects
directly to the server's ICE port (below).

= Packets <protocolmaster:packets>

== Classic: Major Update <protocolmaster:classic-major-update>

#dir("Server -> Master")

Sent on start-up or after a map change. The master assumes the player count
resets to zero. There is no packet id.

#table(
  columns: (auto, auto, 1fr),
  table.header([Field Name], [Field Type], [Notes]),
  [Max Players], [Uint8], [],
  [Port], [Uint16], [],
  [Name], [CP437 String], [at most 31 bytes],
  [Game Mode], [CP437 String], [at most 7 bytes],
  [Map], [CP437 String], [at most 20 bytes],
)

== Classic: Count Update <protocolmaster:classic-count-update>

#dir("Server -> Master")

#table(
  columns: (auto, auto, 1fr),
  table.header([Field Name], [Field Type], [Notes]),
  [Player Count], [Uint8], [sent whenever it changes],
)

== Our Master: `GET /serverlist.json` <protocolmaster:our-master-get-serverlist-json>

#dir("Client <- Master")

An array, the most players first. This is the one way to the list of servers: the
path of the classic masters' file (`services.buildandshoot.com/serverlist.json`),
with more columns. The first ten are the classic file's, in its order (`name`,
`identifier`, `map`, `game_mode`, `country`, `latency`, `players_current`,
`players_max`, `last_updated`, `game_version`) with the same meanings, so one 0.75
parser reads both; what only a server of ours has comes after them. Our master
also takes the classic announce (ENet, UDP 32886, always on), so a 0.75 server lists
there by changing only its master's address.

#table(
  columns: (auto, auto, 1fr),
  table.header([Field Name], [Field Type], [Notes]),
  [`name`], [String], [1..64 bytes],
  [`identifier`], [String], [the address to join: IPv4 when present, else IPv6],
  [`identifier6`], [String], [the IPv6 address when there is one],
  [`map`, `game_mode`], [String], [at most 32 and 16 bytes],
  [`players_current`, `players_max`], [Number], [0..255\; bots count],
  [`game_version`], [String], [`"1.0"` or `"0.75"`],
  [`id`, `key`], [String], [the server's identity on our master],
  [`webrtc`], [Boolean], [true when the server takes browser players],
  [`dtls_fingerprint`], [String], [the server's DTLS certificate, as SDP shows it],
  [`info`], [Object], [the `HELLOINFO` answer, may be absent],
  [`ice_servers`], [Array], [STUN/TURN for this server (`urls`, `username`, `credential`)],
  [`last_seen`], [Number], [Unix seconds],
)

Example row:

```json
{
  "name": "Alpha",
  "identifier": "aos10://203.0.113.5:32887",
  "identifier6": "aos10://[2001:db8::5]:32887",
  "map": "hallway",
  "game_mode": "ctf",
  "country": "BR",
  "players_current": 3,
  "players_max": 32,
  "game_version": "1.0",
  "id": "9f86d081884c7d65",
  "webrtc": true,
  "dtls_fingerprint": "sha-256 AB:CD:...",
  "ice_servers": [{"urls": "stun:stun.example.net:3478"}],
  "last_seen": 1792500000
}
```

Rows are not permanent: a server that stops announcing disappears within 90 s.
Fetch the list when the player opens the browser and on Refresh\; do not poll
faster than every 10 s. `GET /v1/servers/{id}` is one row (the list itself is only `/serverlist.json`).

A row's `game_version` decides the protocol for a plain ENet join: `1.0` is
`aos10://` with the 1.0 magic, `0.75` is `aos://` with connect data 3.

A client on an IPv6-only machine uses `identifier6`\; on a dual-stack machine
use `identifier`.

=== The Classic List Format <protocolmaster:the-classic-list-format>

`GET /serverlist.json` on a classic master is the same array with at least:

#table(
  columns: (auto, auto, 1fr),
  table.header([Key], [Example], [Notes]),
  [`name`], [`"Deuces Wild"`], [],
  [`identifier`], [`"aos://16777343:32887"`], [],
  [`map`], [`"Hallway"`], [],
  [`game_mode`], [`"ctf"`], [],
  [`country`], [`"US"`], [ISO 3166-1 alpha-2],
  [`latency`], [`120`], [ms, measured by the master],
  [`players_current`, `players_max`], [`16`, `32`], [],
  [`last_updated`], [`1301931731`], [Unix seconds],
  [`game_version`], [`"0.75"`], [],
)

Merge both lists by address, ours winning: a server listed twice appears once,
as ours.

== Our Master: `POST /v1/announce` <protocolmaster:our-master-post-v1announce>

#dir("Server -> Master")

Every call is a #strong[signed envelope]:

```json
{"key": "<base64 Ed25519 public key>",
 "body": "<JSON text>",
 "sig": "<base64 Ed25519 signature over body's bytes>"}
```

`body` is a JSON object as a string, so the signature covers its exact bytes.
Every body has `type` and `time` (Unix #strong[milliseconds]). The master
refuses a body more than 5 minutes off its clock, a body it has seen before
(replay), and a type that is not the endpoint's.

#table(
  columns: (auto, auto, 1fr),
  table.header([Field Name], [Field Type], [Notes]),
  [`type`, `time`], [String, Number], [`"announce"`],
  [`name`], [String], [1..64 bytes],
  [`port`], [Number], [the game's UDP port],
  [`map`, `mode`], [String], [at most 32 and 16 bytes],
  [`players_current`, `players_max`], [Number], [],
  [`country`], [String], [at most 3 bytes],
  [`webrtc_port`], [Number], [the ICE UDP mux port\; 0 or absent = no browsers],
  [`dtls_fingerprint`], [String], [as in SDP],
  [`info`], [Object], [the `HELLOINFO` answer],
  [`protocol`], [String], [`"1.0"` (default) or `"0.75"`],
  [`ice_servers`], [Array], [at most 8],
  [`unlisted`], [Boolean], [keep the row off the public list],
)

Answer: `{"id", "identifier", "stale_after", "token_key"}`.

The listed address is the #strong[request's own source address], never one in
the body. The master probes the UDP port with `HELLOINFO` and refuses an
unreachable server with `502`. Announce at start, every 30 s and on a change\;
`{"type": "leave"}` unlists at shutdown.

Errors: `400` malformed or out of range, `401` signature/time/replay, `403`
key not allowed, `404` not listed, `410` a stale answer, `429` too many
servers from one address.

== Our Master: WebRTC Direct (no signalling) <protocolmaster:our-master-webrtc-direct>

`Browser -> Server` (the list row is the only thing the master contributed)

There is no offer endpoint and no long poll: the earlier signalling design
(a browser posts an offer to the master, the server long-polls for it and
answers back through the master) is gone, and current masters refuse those
calls. A browser joins a listed server with WebRTC enabled *directly*:

+ Read the server's row: its address (the identifier's host), `webrtc_port`,
  `dtls_fingerprint` and `ice_servers`.
+ Create the two DataChannels (`reliable`, `unreliable`) before the offer
  (see #xref("protocol10")[Protocol 1.0, WebRTC]).
+ Set the offer's ICE credentials to one random string and build the
  server's answer yourself from the row: `ice-lite`, the same credentials,
  one host candidate at the row's address and `webrtc_port`, the row's
  fingerprint, `setup:passive`. Wait for ICE gathering to complete; do not
  trickle.
+ The server's ICE mux creates the peer at your first STUN request; its
  offer check (full? banned? — the game's policy) runs with the address
  that request came from, and a refusal simply goes unanswered, so the
  client gives up with a timeout.
+ On both channels open, send `connect <n>` (the connect data) on
  `reliable` before any game packet; the server ends with
  `disconnect <reason>`.

The transport that does this — and the room joins below — is
#link(u-ngnet)[ngnet]; its wire is documented in
#link(u-ngnet-manual + "08-wire.html")[the ngnet manual].

== Our Master: Rooms by Join Code <protocolmaster:our-master-join-codes>

`Client -> Server` (through public relays; the master is not involved)

A match started with "Friends join by code" gets a room code (eight
symbols, shown `XXXX - XXXX`, optionally protected by a password). The
*server* opens the room — the master never learns the code: it is never
announced, there is no `/v1/join` endpoint, and the row stays off the
public list unless the host also lists it. The two sides meet through
#link(u-atyha)[Atyha] over free public Nostr relays (the code and the
optional password authenticate both sides with CPace, so the relays learn
nothing they could join with), exchange one complete SDP offer and answer
through the room, and connect directly over WebRTC with no forwarded port.
A browser and the desktop client join the same way, through #link(u-ngnet)[ngnet]'s
room client; failures surface as transport codes (wrong password, no
relay, no room under that code, refused by the host with its reason).

== Our Master: `POST /v1/token` <protocolmaster:our-master-post-v1token>

#dir("Client -> Master")

Our server admits a UDP player from a #strong[non-local] address only with a
token from the master, so a join flood is rate-limited there. After the
Greeting:

```json
{"address": "203.0.113.5:32887", "nonce": "<base64 of the Greeting's 128 bytes>"}
```

Answer: `{"certificate": "<base64>", "signature": "<base64>"}`, sent as the
`Client Certificate` with `isValid = 1`:

#table(
  columns: (auto, 1fr),
  table.header([Part], [Bytes]),
  [Certificate], [`"SADT"`, version `Uint8` 1, the server's Ed25519 public key (32), expiry `Uint64` little-endian (Unix seconds, 60 s on), nonce length `Uint8`, the nonce],
  [Signature], [Ed25519 by the master over the certificate (64)],
)

`404` when no server is listed at that address, `429` over the limit. Never
cache a token: one token is one connection. Not needed for a local address,
for WebRTC (a direct or room join passes the server's own offer checks
instead), or while the server has no token key.

= Client Checklist <protocolmaster:client-checklist>

+ Read the list over HTTPS with a timeout (5 s) and a retry (once)\; treat
  "not JSON" as unreachable.
+ Merge our list with the classic list by address, ours winning.
+ Keep the selected row when the list refreshes.
+ Join a row: `aos10://` is 1.0 over ENet, `aos://` is 0.75, a code is WebRTC.
+ Ask #xref("protocolping")[`HELLOINFO`] for the details panel.
+ In a browser only our 1.0 rows are joinable, and only when `webrtc: true`.
+ Fetch a connect token when the server asks, and retry the join once.
+ Never show protocol jargon to a player.

= Other Resources <protocolmaster:other-resources>

- #xref("protocol075")[Protocol 0.75] and #xref("protocol10")[Protocol 1.0].
- #xref("protocolping")[Ping] — `HELLO`, `HELLOLAN`, `HELLOINFO`, map previews.
- #link(u-master)[github.com/ngspades/master-server] — this master's source;
  #link(u-ngnet)[github.com/ngspades/ngnet] — the announce/list client and the
  WebRTC transport (#link(u-ngnet-manual)[its manual]).
- #link(u-server-manual)[The server manual] — announcing, tokens and join
  codes from a server operator's side.
