#!/usr/bin/env python3
"""Sends made-up telemetry to the dashboard server, to test the phone page
without the game. A truck drives a slow loop near Paris; every 15 s an event
(fine, toll, delivery) fires.  usage: fake_telemetry.py [seconds]"""
import json
import math
import socket
import sys
import time

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
x, z = -30120.0, 5847.0
heading = 0.0
seq = 0
start = time.time()
duration = float(sys.argv[1]) if len(sys.argv) > 1 else 1e9
events = [("player.fined", "speeding", 350), ("player.tollgate.paid", "", 12), ("job.delivered", "", 4820)]
game_time = 3 * 1440 + 14 * 60 + 25

while time.time() - start < duration:
    t = time.time() - start
    speed = 22 + 6 * math.sin(t / 7)          # m/s, ~58-101 km/h
    heading = (heading + 0.0015) % 1.0        # slow left turn
    brg = (1 - heading) * 2 * math.pi
    x += math.sin(brg) * speed * 0.05 * 2     # 2x
    z -= math.cos(brg) * speed * 0.05 * 2
    game_time += 0.05 * 19 / 60 * 60 / 60     # ~19x
    event = {"seq": seq, "kind": "", "text": "", "amount": 0}
    if int(t) and int(t) % 15 == 0 and int(t) // 15 > seq:
        seq = int(t) // 15
        k, txt, amt = events[(seq - 1) % len(events)]
        fake_event = {"seq": seq, "kind": k, "text": txt, "amount": amt}
    event = locals().get("fake_event", event)
    msg = {
        "v": 1, "paused": 0, "speed": speed, "cruise": 25 if t % 40 > 20 else 0, "rpm": 1100 + 500 * math.sin(t),
        "rpmMax": 2500, "gear": 10, "dgear": 10 + int(math.sin(t / 7) * 2), "gears": 12,
        "fuel": 512 - t * 0.2, "fuelCap": 1100, "fuelRange": 1350 - t * 0.5, "fuelAvg": 0.312, "fuelWarn": 0,
        "navDist": max(0, 412000 - t * 900), "navTime": max(0, 18000 - t * 40), "limit": 80 / 3.6,
        "gameTime": int(game_time), "rest": 312 - int(t / 10), "scale": 19,
        "pbrake": 0, "mbrake": int(t % 10 < 3), "retarder": int(t % 10 < 3) * 2, "lb": int((t % 12 < 3) and (t * 2 % 2 < 1)),
        "rb": 0, "hazard": 0, "low": 1, "high": 0, "beacon": 0, "engine": 1, "electric": 1, "air": 120, "airWarn": 0,
        "water": 86, "throttle": .5, "brake": 0, "odo": 123456,
        "wear": {"engine": .03, "trans": .02, "cabin": .05, "chassis": .04, "wheels": .07, "trailer": .02, "cargo": .015},
        "pos": [x, 40.0, z], "heading": heading, "truck": "Scania S 730",
        "job": {"cargo": "Electronics", "from": "Paris", "fromCo": "Batisse", "to": "Berlin", "toCo": "Tradeaux",
                "income": 9840, "due": 3 * 1440 + 22 * 60, "km": 1052, "mass": 18200, "loaded": 1},
        "event": event,
    }
    s.sendto(json.dumps(msg).encode(), ("127.0.0.1", 30101))
    time.sleep(0.05)
