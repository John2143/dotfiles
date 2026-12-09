"""Home Assistant camera WebRTC session shared by the feed and the listen player.

No STUN servers are configured. Home Assistant advertises
``stun:stun.home-assistant.io`` for frontends outside the LAN, but these clients
always talk to go2rtc on the LAN, and passing those servers to aiortc costs
5 s of ICE gathering per connect: aioice waits its full timeout even when every
reply arrives in milliseconds, so the first frame would arrive 5 s later than
with host candidates alone (measured: 0.01 s vs 5.01 s).
"""

import asyncio
import json

ANSWER_TIMEOUT = 20.0


class CameraCall:
    """One authenticated `camera/webrtc/offer` session for one camera entity."""

    def __init__(self, entity, ws_url, token, media, on_track):
        self.entity = entity
        self.ws_url = ws_url
        self.token = token
        self.media = media                    # ("video",) or ("audio",)
        self.on_track = on_track              # called with each incoming track
        self.ws = None
        self.pc = None
        self.session_id = None
        self.error = None
        self.closed = asyncio.Event()
        self._answer = None
        self._events = None
        self._next_id = 0

    def _request_id(self):
        """Home Assistant rejects ids that do not increase within a connection."""
        self._next_id += 1
        return self._next_id

    async def connect(self):
        import websockets
        from aiortc import RTCPeerConnection, RTCConfiguration, RTCSessionDescription

        self.ws = await websockets.connect(
            self.ws_url, max_size=None, ping_interval=20, ping_timeout=20, close_timeout=5
        )
        await self.ws.recv()
        await self.ws.send(json.dumps({"type": "auth", "access_token": self.token}))
        auth = json.loads(await self.ws.recv())
        if auth.get("type") != "auth_ok":
            raise RuntimeError("Home Assistant rejected the token")

        self.pc = RTCPeerConnection(RTCConfiguration(iceServers=[]))
        for kind in self.media:
            self.pc.addTransceiver(kind, direction="recvonly")
        self.pc.on("track", self.on_track)

        offer = await self.pc.createOffer()
        await self.pc.setLocalDescription(offer)
        self._answer = asyncio.get_running_loop().create_future()
        self._events = asyncio.ensure_future(self._pump())
        await self.ws.send(
            json.dumps(
                {
                    "id": self._request_id(),
                    "type": "camera/webrtc/offer",
                    "entity_id": self.entity,
                    "offer": self.pc.localDescription.sdp,
                }
            )
        )
        answer = await asyncio.wait_for(self._answer, ANSWER_TIMEOUT)
        await self.pc.setRemoteDescription(RTCSessionDescription(sdp=answer, type="answer"))
        return self

    async def _pump(self):
        try:
            async for raw in self.ws:
                message = json.loads(raw)
                if message.get("type") == "result" and message.get("success") is False:
                    self.error = (message.get("error") or {}).get("message") or "request failed"
                    if not self._answer.done():
                        self._answer.set_exception(RuntimeError(self.error))
                    break
                event = message.get("event")
                if not isinstance(event, dict):
                    continue
                kind = event.get("type")
                if kind == "session":
                    self.session_id = event.get("session_id")
                elif kind == "answer":
                    if not self._answer.done():
                        self._answer.set_result(event["answer"])
                elif kind == "candidate":
                    self._add_candidate(event.get("candidate") or {})
                elif kind == "error":
                    self.error = event.get("message") or event.get("code") or "webrtc error"
                    if not self._answer.done():
                        self._answer.set_exception(RuntimeError(self.error))
                    break
        except Exception as error:  # noqa: BLE001 - any transport error ends the session
            self.error = str(error)
            if self._answer is not None and not self._answer.done():
                self._answer.set_exception(error)
        finally:
            self.closed.set()

    def _add_candidate(self, candidate):
        from aiortc import RTCIceCandidate

        sdp = candidate.get("candidate")
        if not sdp:
            return
        parts = sdp.split()
        if parts and parts[0].startswith("candidate:"):
            parts[0] = parts[0].split(":", 1)[1]
        if len(parts) < 8 or parts[6] != "typ":
            return
        try:
            parsed = RTCIceCandidate(
                component=int(parts[1]),
                foundation=parts[0],
                ip=parts[4],
                port=int(parts[5]),
                priority=int(parts[3]),
                protocol=parts[2],
                type=parts[7],
                sdpMid=candidate.get("sdpMid"),
                sdpMLineIndex=candidate.get("sdpMLineIndex"),
            )
            asyncio.ensure_future(self.pc.addIceCandidate(parsed))
        except (ValueError, IndexError):
            # go2rtc normally reaches the candidates embedded in our offer.
            pass

    async def close(self):
        if self._events is not None:
            self._events.cancel()
            await asyncio.gather(self._events, return_exceptions=True)
        if self.pc is not None:
            try:
                await self.pc.close()
            except Exception:  # noqa: BLE001
                pass
        if self.ws is not None:
            try:
                await self.ws.close()
            except Exception:  # noqa: BLE001
                pass
