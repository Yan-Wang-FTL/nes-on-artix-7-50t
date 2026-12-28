# NES on the Digilent Nexys A7-50T

Run an NTSC NES core on an Artix-7 **XC7A50T-CSG324-1**. The FPGA reads an iNES image from microSD, uses onboard DDR2 for program ROM, and drives VGA and mono audio. A PC can send gamepad input through the board's USB-UART interface.

This port builds on [Deltsov Ignatiy's Nexys 4 DDR implementation](https://github.com/deltsovignatiy/nexys4ddr_fpga_nes). The project script and top-level module retain their original names.

[First boot](#first-boot) · [Gamepad](#connect-a-gamepad) · [Multiple games](#select-a-game) · [Diagnostics](#diagnostics) · [Design](#design-notes)

## First boot

Start with the included [nestest ROM](nestest/nestest.nes). This lets you check the board, video and controller before trying a different cartridge.

You need a Nexys A7-50T, a USB data cable for programming and UART, a VGA display and cable, and a spare microSD card with a reader. The build was tested with Vivado 2026.2. Install Artix-7 device support.

### 1. Prepare a test card

The bootloader reads raw sectors. Copying a file into a FAT filesystem will leave the iNES header in the wrong place.

From the repository root, use Python 3 to create a 2 MiB image with the test ROM at byte zero.

```sh
python -c "from pathlib import Path; p = Path('nestest/nestest.nes'); p.with_suffix('.img').write_bytes(p.read_bytes().ljust(1 << 21, bytes(1)))"
```

**Back up the card and verify the target device. Flashing the image overwrites the card's partition information.** Write `nestest/nestest.img` to the whole card with a raw image writer such as balenaEtcher. Decline any prompt to format the card afterward. Eject the card and insert it into the board.

### 2. Build and program the FPGA

With SW0 off, connect the VGA display and the board's programming USB port. Power on the board. In the **Vivado Tcl Console**, set the working directory to the repository root and run the following once.

```tcl
source nexys4ddr_fpga_nes.tcl -notrace
```

1. Check that the project targets `xc7a50tcsg324-1`. Leave `SIMULATION` commented out in [defines.vh](src/include/defines.vh).
2. Choose **Generate Bitstream** and allow synthesis and implementation to run.
3. Open **Hardware Manager**, select **Open Target → Auto Connect**, then **Program Device** with the generated bitstream. Check that **DONE** lights up.

For later builds, reopen `nexys4ddr_fpga_nes_xpr/nexys4ddr_fpga_nes.xpr`. Programming over JTAG lasts until the FPGA is reconfigured or powered off.

### 3. Start the test ROM

Leave SW3 through SW15 off. Turn on **SW2** for UART player 1, optionally **SW1** for audio, then **SW0** to boot.

Look for **LED5** (card detected), **LED7** (image loaded) and **LED1** (CPU out of reset). The display should show the nestest menu with **Run all tests** selected. The black bars on both sides are expected.

## Connect a gamepad

Plug an SDL-compatible controller into the **PC**. Keep the board connected over USB. Install [uv](https://docs.astral.sh/uv/) and run these commands from the repository root.

```sh
uv sync --project python --locked
uv run --project python python/gamepad.py --list
uv run --project python python/gamepad.py --test
```

Choose a controller listed as `mapped: True`. Press **Start** and look for `0x08 Start`. Release it and look for `0x00 Released`. Preview mode leaves the serial port closed. Press **Ctrl+C** to stop it.

Replace `PORT_NAME` with the board's UART port shown by `--list`.

```sh
uv run --project python python/gamepad.py --port PORT_NAME
```

Press **Start** again to run the selected test on the FPGA. With SW2 on and SW3 and SW4 off, LED11 follows Start. Compare the results with the [nestest instructions](nestest/nestest.txt).

| PC control | NES input | LED for player 1 |
| --- | --- | --- |
| A | A | 8 |
| B or X | B | 9 |
| Back | Select | 10 |
| Start | Start | 11 |
| D-pad or left stick | Up, Down, Left, Right | 12, 13, 14, 15 respectively |

The D-pad takes priority over the stick. Use `--index 1` to select device 1, `--swap-ab` to swap the face buttons, or `--deadzone 0.3` to adjust stick sensitivity. The default dead zone is 0.45.

The [bridge](python/gamepad.py) sends one binary byte at **115200 baud, 8N1** on changes and about every 16 ms. Bits 0 through 7 follow the table from A to Right. It sends zero on disconnect or normal exit. The old `python/main.py` keyboard launcher has been removed.

## Select a game

Each slot starts at a multiple of **2 MiB** (4,096 sectors of 512 bytes). Place the complete iNES file, including its 16-byte header, at the start of its slot. Use uncompressed, trainer-free images you have permission to use. The slot spacing is independent of the cartridge's supported memory sizes.

**Migration from 1 MiB slots:** Rebuild multi-game images from the original ROMs before flashing. Slot 0 stays at byte zero. The new loader reads old slot 2 when you select slot 1 on an old card.

Leave the final 64 KiB of each slot blank for future save data. The loader does not read or write saves yet. A 1 MiB PRG ROM plus its 16-byte header now fits within a single slot.

The [boot controller](src/cartridge/nes_boot_controller.v) reverses the eight switch bits. **SW15 is the least significant bit** and SW8 is the most significant. Leave unlisted slot switches off.

| Slot | Byte offset | Switches on among SW8–SW15 |
| --- | ---: | --- |
| 0 | 0 | None |
| 1 | 2,097,152 | SW15 |
| 2 | 4,194,304 | SW14 |
| 3 | 6,291,456 | SW15 and SW14 |

To add a second game, save this Python script as `make_image.py` in the repository root. It creates a local image and leaves the card untouched.

```python
from pathlib import Path
import sys

slot = 1 << 21
reserved = 64 * 1024
roms = [Path("nestest/nestest.nes"), Path(sys.argv[1])]
images = []
for path in roms:
    data = path.read_bytes()
    if not 16 <= len(data) <= slot - reserved or data[:4] != b"NES\x1a":
        raise SystemExit(f"Invalid iNES header or slot size in {path}")
    if data[6] & 4:
        raise SystemExit(f"Trainer present in {path}")
    images.append(data.ljust(slot, b"\0"))
Path("nestest/two-games.img").write_bytes(b"".join(images))
```

Run it from the repository root, replacing `game.nes` with your ROM filename.

```sh
python make_image.py game.nes
```

Flash `nestest/two-games.img` as above. Set SW0 off, select the slot, then turn SW0 on. To reload after changing the switches while running, press **BTNC**. **CPU RESET** resets the NES core without selecting a new image.

## Diagnostics

| Control | Function |
| --- | --- |
| SW0 | Off holds system reset and shows the slot switches on LED8–15. On starts boot. |
| SW1 | On enables audio output. |
| SW2 | On assigns UART to player 1. Off assigns UART to player 2. |
| SW3 | Off displays player 1 buttons. On displays player 2 buttons. |
| SW4 | On overrides SW3 and displays input diagnostics while running. |

| Symptom | Check |
| --- | --- |
| LED0 off | Turn on SW0 and release BTNC. |
| LED5 off | Check that the microSD card is seated. |
| LED5 on, LED7 off | Try slot 0 with the raw nestest image. LED6 indicates card enable, not a successful read. |
| LED7 on, LED1 off | Check CPU RESET. LED2–4 show CPU instruction, PPU register and NMI activity. Short pulses can be hard to see. |
| Preview works but Start has no effect | Exit preview, close other serial clients, verify the COM port and set SW2 on. |
| Gray screen with side bars | Check LED7 and LED1, then retry nestest before investigating mapper compatibility. |

With **SW4 on**, LED15 confirms diagnostic mode and LED14 shows the filtered SW2 state. LED8–13 record events until their respective logic resets. Use BTNC to start a fresh check.

| LED | Event recorded |
| --- | --- |
| 8 | UART RX went low |
| 9 | UART receiver decoded a byte |
| 10 | A byte reached the CPU clock domain |
| 11 | PS/2 clock falling edge |
| 12 | Nonzero PS/2 controller state received |
| 13 | Player 1 A button observed |

## Design notes

The [top level](src/nexys4ddr_fpga_nes_top.v) connects the RP2A03 CPU/APU, RP2C02 PPU, cartridge, video and input logic. The 50T port retargets the three Clocking Wizard IPs and DDR2 MIG.

- **Cartridge** — [cartridge.v](src/cartridge/cartridge.v) uses DDR2 for PRG ROM, 32 KiB of PRG RAM and 256 KiB of CHR storage. Eight independently enabled 32 KiB CHR banks share a read-data multiplexer.
- **Video** — The [video controller](src/ppu/video_output_controller.v) stores six-bit palette indices in dual-clock distributed RAM. This saves 122,880 bits over an eight-bit 256 × 240 buffer. Doubling each pixel and line produces a centered 512 × 480 picture within 640 × 480 VGA.
- **Input** — [input_devices.v](src/input/input_devices.v) routes UART and PS/2 input to the two NES controller ports and records diagnostic events.

### Compatibility and test coverage

The RTL implements mapper **0** (NROM), **1** (MMC1), **2** (UxROM), **3** (CNROM), **4** (MMC3) and **7** (AxROM). Check the mapper of the exact ROM revision, especially for translations. Experimental **Mapper 199** support targets the Waixing FS309 board with 7-bit PRG banks, 8 KiB CHR RAM with MMC3 page selection for the Waixing Sanguo Waizhuan revision and 12 KiB of CPU-visible RAM at `$5000-$7FFF`. It shares MMC3 mirroring and clocks the IRQ filter from raw PPU A12. Other mapper 199 revisions may need unbanked CHR RAM. RAM writes are enabled throughout that window. Saves do not persist across power cycles.

For a verified FS309 image, use an iNES header declaring mapper 199. The loader does not automatically reclassify mapper 74 images. See [NESdev Mapper 199](https://www.nesdev.org/wiki/INES_Mapper_199).

Hardware checks covered the displayed nestest instruction groups and Super Mario Bros. with VGA, audio and UART input. The Python bridge passed a virtual SDL controller test. End-to-end physical gamepad testing remains open. Direct keyboard input through the board's USB host port remains unresolved.

### Original design diagrams

These upstream diagrams describe the original architecture. Refer to the linked RTL for the 50T memory layout and input diagnostics.

![NES system architecture](readme_image/Struct_NES.drawio.png)

[Cartridge](readme_image/Struct_cartridge.drawio.png) · [SD bootloader](readme_image/Struct_bootloader_SD_card.drawio.png) · [ROM layout](readme_image/ROMsImages.drawio.png)

## Credits and license

Original HDL and diagrams by [Deltsov Ignatiy](https://github.com/deltsovignatiy/nexys4ddr_fpga_nes). See the [MIT license](LICENSE). The bundled nestest ROM and [documentation](nestest/nestest.txt) are by Kevin Horton.
