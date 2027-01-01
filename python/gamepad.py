"""Bridge up to two SDL gamepads to the Nexys A7 NES over UART."""
import argparse
import os
import sys
import time

os.environ["SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS"] = "1"
os.environ["PYGAME_HIDE_SUPPORT_PROMPT"] = "1"
import pygame as pg
from pygame._sdl2 import controller
import serial
from serial.tools import list_ports


def read_pad(pad, deadzone=0.45, swap=False):
    """NES byte in LSB-first order: A B Select Start Up Down Left Right."""
    button = pad.get_button
    x = pad.get_axis(pg.CONTROLLER_AXIS_LEFTX)
    y = pad.get_axis(pg.CONTROLLER_AXIS_LEFTY)
    threshold = round(32767 * deadzone)
    left = button(pg.CONTROLLER_BUTTON_DPAD_LEFT)
    right = button(pg.CONTROLLER_BUTTON_DPAD_RIGHT)
    up = button(pg.CONTROLLER_BUTTON_DPAD_UP)
    down = button(pg.CONTROLLER_BUTTON_DPAD_DOWN)
    # Prefer the D-pad over the stick, including when their directions disagree.
    if not (left or right or up or down):
        left, right = x < -threshold, x > threshold
        up, down = y < -threshold, y > threshold
    a = button(pg.CONTROLLER_BUTTON_A)
    b = button(pg.CONTROLLER_BUTTON_B) or button(pg.CONTROLLER_BUTTON_X)
    if swap:
        a, b = b, a
    bits = (a, b, button(pg.CONTROLLER_BUTTON_BACK), button(pg.CONTROLLER_BUTTON_START),
            up and not down, down and not up, left and not right, right and not left)
    return sum(int(bool(pressed)) << i for i, pressed in enumerate(bits))


def packet(p1, p2):
    data = bytes((0xA5, p1, p2))
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = ((crc << 1) ^ (0x07 if crc & 0x80 else 0)) & 0xFF
    return data + bytes((crc,))


def connect(pads, indices):
    # SDL indices can change after removal. Keep live assignments by instance ID.
    used = {entry[0] for entry in pads if entry}
    for slot in sorted(range(2), key=lambda n: indices[n] is None):
        if pads[slot]:
            continue
        for i in range(controller.get_count()):
            if indices[slot] not in (None, i) or not controller.is_controller(i):
                continue
            instance = pg.joystick.Joystick(i).get_instance_id()
            if instance in used:
                continue
            pad = controller.Controller(i)
            pads[slot] = (instance, pad)
            used.add(instance)
            print(f"P{slot+1}: {pad.name} (SDL index {i})", flush=True)
            break


def describe(value):
    keys = ("A", "B", "Select", "Start", "Up", "Down", "Left", "Right")
    names = " ".join(k for i, k in enumerate(keys) if value & (1 << i))
    return f"0x{value:02X} {names or 'Released'}"


def player_states(pads, args):
    states = tuple(read_pad(e[1], args.deadzone, args.swap_ab) if e else 0 for e in pads)
    # Count connected pads, including an idle controller with no buttons pressed.
    if args.dup and pads.count(None) == 1:
        value = states[1] if pads[0] is None else states[0]
        return value, value
    return states


def run(args):
    pg.display.init()
    pg.joystick.init()
    controller.init()
    pg.event.pump()
    if args.list:
        print("Controllers:", controller.get_count())
        for i in range(controller.get_count()):
            print(i, pg.joystick.Joystick(i).get_name(), "mapped:", controller.is_controller(i))
        for item in list_ports.comports():
            print(item.device, item.description)
        return
    pads = [None, None]
    last = None
    refresh = scan = 0
    print("Preview only" if args.test else f"NES UART {args.port} at 115200 8N1")
    print("Waiting for mapped controllers. Ctrl+C to exit.")
    port = None if args.test else serial.Serial(args.port, 115200, write_timeout=0.25)
    try:
        while True:
            pg.event.pump()
            pg.event.clear()
            now = time.monotonic()
            for slot, entry in enumerate(pads):
                if entry and not entry[1].attached():
                    entry[1].quit()
                    pads[slot] = None
                    print(f"P{slot+1} disconnected", flush=True)
                    scan = now + 0.25
            if now >= scan and None in pads:
                connect(pads, (args.p1_index, args.p2_index))
                scan = now + 0.25
            state = player_states(pads, args)
            if port is not None and (state != last or now >= refresh):
                port.write(packet(*state))
                refresh = now + 0.016
            if state != last and args.test:
                print(f"P1 {describe(state[0])} | P2 {describe(state[1])}", flush=True)
            last = state
            time.sleep(0.004)
    finally:
        if port is not None:
            try:
                port.write(packet(0, 0))
            finally:
                port.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", default="COM5")
    parser.add_argument("--p1-index", "--index", type=int, help="P1 SDL index")
    parser.add_argument("--p2-index", type=int, help="P2 SDL index")
    parser.add_argument("--deadzone", type=float, default=0.45)
    parser.add_argument("--dup", action="store_true",
                        help="send a single connected gamepad to both players")
    parser.add_argument("--swap-ab", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--list", action="store_true", help="show devices and exit")
    mode.add_argument("--test", action="store_true", help="print NES bytes without opening serial")
    args = parser.parse_args()
    if any(i is not None and i < 0 for i in (args.p1_index, args.p2_index)):
        parser.error("SDL indices must be nonnegative")
    if args.p1_index is not None and args.p1_index == args.p2_index:
        parser.error("P1 and P2 must use different SDL indices")
    if not 0 <= args.deadzone < 1:
        parser.error("--deadzone must be between 0 and 1 (exclusive upper bound)")
    try:
        run(args)
    except KeyboardInterrupt:
        print("Stopped.")
    except serial.SerialException as exc:
        sys.exit(f"Serial error: {exc}. Close other serial clients or Vivado serial channel and check --port.")
    except pg.error as exc:
        sys.exit(f"Controller error: {exc}")
    finally:
        pg.quit()


if __name__ == "__main__":
    main()
