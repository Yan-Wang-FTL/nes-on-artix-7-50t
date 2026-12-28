"""Bridge an SDL gamepad to the Nexys A7 NES controller byte over UART."""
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


def select_pad(index):
    for i in range(controller.get_count()):
        if (index is None or i == index) and controller.is_controller(i):
            return controller.Controller(i)
    return None


def send(port, state):
    if port is not None:
        port.write(bytes([state]))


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
    pad = None
    port = None
    last = None
    refresh = 0
    print("Preview only" if args.test else f"NES UART {args.port} at 115200 8N1")
    print("D-pad / left stick, A, B or X, Back, Start. Ctrl+C to exit.")
    print("Waiting for a mapped controller. Use --list to inspect devices.")
    try:
        while True:
            pg.event.pump()
            pg.event.clear()
            if pad is not None and not pad.attached():
                send(port, 0)
                pad.quit()
                pad = None
                last = None
                print("Controller disconnected. Buttons released. Waiting for reconnect.")
            if pad is None:
                pad = select_pad(args.index)
                if pad is None:
                    time.sleep(0.25)
                    continue
                print("Connected:", pad.name, flush=True)
                if not args.test and port is None:
                    port = serial.Serial(args.port, 115200, write_timeout=0.25)
                    send(port, 0)
            state = read_pad(pad, args.deadzone, args.swap_ab)
            now = time.monotonic()
            if state != last or now >= refresh:
                send(port, state)
                refresh = now + 0.016
            if state != last and args.test:
                keys = ("A", "B", "Select", "Start", "Up", "Down", "Left", "Right")
                print(f"0x{state:02X}", " ".join(k for i,k in enumerate(keys) if state & (1<<i)) or "Released", flush=True)
            last = state
            time.sleep(0.004)
    finally:
        if port is not None:
            try:
                send(port, 0)
            finally:
                port.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", default="COM5")
    parser.add_argument("--index", type=int, help="SDL device index (default: first mapped pad)")
    parser.add_argument("--deadzone", type=float, default=0.45)
    parser.add_argument("--swap-ab", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--list", action="store_true", help="show devices and exit")
    mode.add_argument("--test", action="store_true", help="print NES bytes without opening serial")
    args = parser.parse_args()
    if not 0 <= args.deadzone < 1:
        parser.error("--deadzone must be between 0 and 1 (exclusive upper bound)")
    try:
        run(args)
    except KeyboardInterrupt:
        print("Stopped.")
    except serial.SerialException as exc:
        sys.exit(f"Serial error: {exc}. Close the keyboard bridge or Vivado serial channel and check --port.")
    except pg.error as exc:
        sys.exit(f"Controller error: {exc}")
    finally:
        pg.quit()


if __name__ == "__main__":
    main()
