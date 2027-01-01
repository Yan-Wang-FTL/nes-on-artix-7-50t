# NES on the Digilent Nexys A7-50T

Run an NTSC NES core on an Artix-7 **XC7A50T-CSG324-1**. The FPGA reads an iNES image from microSD, uses onboard DDR2 for program ROM, and drives VGA and mono audio. A PC can send gamepad input through the board's USB-UART interface.

This port builds on [Deltsov Ignatiy's Nexys 4 DDR implementation](https://github.com/deltsovignatiy/nexys4ddr_fpga_nes). The project script and top-level module retain their original names.

[First boot](#first-boot) · [Gamepad](#connect-a-gamepad) · [Multiple games](#select-a-game) · [Saves](#save-and-restore) | [Diagnostics](#diagnostics) · [Design](#design-notes)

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

Leave SW3 through SW15 off for slot 0 with default options. Turn on **SW1** for optional audio, then **SW0** to boot.

Look for **LED5** (card detected), **LED7** (image loaded) and **LED1** (CPU out of reset). The display should show the nestest menu with **Run all tests** selected. The black bars on both sides are expected.

## Connect a gamepad

Plug one or two SDL-compatible controllers into the **PC**. Keep the board connected over USB. Install [uv](https://docs.astral.sh/uv/) and run these commands from the repository root.

```sh
uv sync --project python --locked
uv run --project python python/gamepad.py --list
uv run --project python python/gamepad.py --test
```

The first two mapped controllers default to P1 and P2. Use `--p1-index 1 --p2-index 0` to reverse their order on the PC. Press **Start** and look for `0x08 Start`. Release it and look for `0x00 Released`. Preview mode leaves the serial port closed. Press **Ctrl+C** to stop it.

Replace `PORT_NAME` with the board's UART port shown by `--list`.

```sh
uv run --project python python/gamepad.py --port PORT_NAME
```

Press **Start** again to run the selected test on the FPGA. Compare the results with the [nestest instructions](nestest/nestest.txt).

| PC control | NES input |
| --- | --- |
| A | A |
| B or X | B |
| Back | Select |
| Start | Start |
| D-pad or left stick | Up, Down, Left, Right |

The D-pad takes priority over the stick. Use `--p1-index 1` to select device 1 for P1, `--swap-ab` to swap the face buttons, or `--deadzone 0.3` to adjust stick sensitivity. The default dead zone is 0.45.

The [bridge](python/gamepad.py) sends four bytes at **115200 baud, 8N1** on changes and about every 16 ms. The format is `A5 P1 P2 CRC8`. Each player uses bits 0–7 in the order above. CRC-8 covers the first three bytes (polynomial 0x07, initial value 0, MSB first, no final XOR). For example, P1 Start and P2 A produce `A5 08 01 27`. Update both the bitstream and bridge together. Single-byte input is no longer supported.

A missing pad sends zero. Unplugging one pad leaves the other in its assigned slot. Explicit indices refer to the current SDL enumeration and may need updating after reconnecting. The bridge releases both players on normal exit. The FPGA drops incomplete frames after about 2 ms of silence and releases all buttons after about 250 ms without a valid frame.

## Select a game

Each slot starts at a multiple of **2 MiB** (4,096 sectors of 512 bytes). Place the complete iNES file, including its 16-byte header, at the start of its slot. Use uncompressed, trainer-free images you have permission to use. The slot spacing is independent of the cartridge's supported memory sizes.

**Migration from 1 MiB slots:** Rebuild multi-game images from the original ROMs before flashing. Slot 0 stays at byte zero. The new loader reads old slot 2 when you select slot 1 on an old card.

Reserve the final **64 KiB** of each slot for [saves](#save-and-restore). Fill this area with zeros when creating a new card. A 1 MiB PRG ROM and its 16-byte header fit in the remaining space. **Reflashing an entire slot overwrites its saves.** Back up all used slots before replacing a game or rebuilding a card.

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

## Save and restore

Use a dedicated raw microSD card prepared with the 2 MiB slot layout above. The board writes raw sectors directly. Back up the card before saving.

1. Boot with SW3 off to see save status on LED15-8. Leave SW4 off for normal use. Wait for LED7 and for the game to start.
2. Save using the game's own menu and wait for it to finish updating cartridge RAM. The board copies the first 12 KiB of physical PRG RAM for every supported mapper. CPU registers, PPU state and internal NES RAM are outside this snapshot.
3. Wait for LED15, then press and release BTNU once. No switch is required to save. The NES keeps running while a frozen shadow copy is written.
4. LED14 indicates a write in progress. Wait for **LED13** before resetting, turning off power or removing the card. After success, LED8 is off for bank A and on for B. If LED12 lights, record LED11-8 as an error code and reboot with the original card inserted.
5. LED13 stays lit after success until a new write starts or the system resets. Wait for LED15 before pressing BTNU again. A held button cannot repeat. Presses during boot, writes and RAM synchronization are discarded. Release BTNU before retrying.
6. To restore, select the same slot and boot with SW4 off using BTNC or a power cycle. Choose Continue or Load in the game. The CPU RESET button alone does not reload the card.

### Recovery and diagnostics

Each save writes 24 data sectors followed by a commit sector in the alternate bank. The previous bank remains available if the new payload fails validation. Bank A occupies slot-relative sectors 3968-4031 and B occupies 4032-4095. Each uses its first 24 sectors and its last sector. A ROM CRC32 covers the header, PRG and CHR bytes, excluding padding. A separate CRC32 covers the snapshot and eight metadata bytes.

Boot checks the slot, ROM ID, both checksums as applicable and adjacent 8-bit sequence numbers, including wraparound. It re-reads the selected payload into shadow RAM and verifies it before copying it into PRG RAM. Without a usable copy the first 12 KiB start cleared. Read errors, conflicting sequences or an unrecognized target can block writes. If LED15 never lights, release BTNU and check the card and boot diagnostics before trying again. Reinserted cards require a reboot.

- With SW3 on after a normal scan, LED9 and LED8 indicate verified A and B records. LED14 indicates a scan I/O error or sequence conflict. These LEDs show the boot scan until the next boot.
- Booting with SW4 on skips the save scan, clears the snapshot region in RAM and disables writes for that session. In the scan view, 0x81 means bypass and 0x82 means the selected payload failed its second read. Reboot with SW4 off for normal operation.

## Diagnostics

| Control | Function |
| --- | --- |
| SW0 | Off holds system reset and shows the slot switches on LED8–15. On starts boot. |
| SW1 | On enables audio output. |
| SW2 | Unused. Player order is fixed by the PC bridge. |
| SW3 | Off shows save status. On shows the boot scan result. |
| SW4 | On at boot skips save restore and disables save writes until the next boot. Off enables normal operation. |
| SW5-SW7 | Unused. |
| BTNU | Press once to save PRG RAM when ready. |

### LED reference

LED0–7 always show system signals. LED15–8 change with reset and SW3. Read LED15–8 as one byte, with LED15 as bit 7 and LED8 as bit 0. A lit LED means 1.

**During system reset** (SW0 off or BTNC held), LED15–8 mirror SW15–8 so you can check the ROM slot before boot. This takes priority over SW3.

#### System signals (LED0–7)

| LED | Meaning when lit |
| --- | --- |
| 0 | System reset released. SW0 is on and BTNC is released. |
| 1 | CPU reset released. |
| 2 | The CPU signals a new instruction. |
| 3 | The CPU is reading or writing a PPU register. |
| 4 | The PPU asserts its non-maskable interrupt (NMI) signal. |
| 5 | The microSD socket detects a card. |
| 6 | The SD interface is enabled. LED7 indicates whether boot completed. |
| 7 | ROM loading and PRG RAM initialization are complete, including any save restore or bypass. |

LED2–4 show live signals. Short pulses may appear dim or be invisible.

#### Save status (SW3 off, default)

| LED | Meaning |
| --- | --- |
| 15 | Ready for a new save. Press and release BTNU once. |
| 14 | Save in progress. Keep the board powered and the card inserted. |
| 13 | Last save succeeded. Stays lit when LED15 comes back on. |
| 12 | Save failed. Read LED11–8 using the table below. |
| 11–8 | With LED13 on, LED11–9 are off and LED8 identifies the bank just written (off for A, on for B). With LED12 on, these four LEDs encode the error. |

For example, lit LEDs 15, 13 and 8 give `0xA1`. The last save went to bank B and the board is ready to save again.

**Write errors** apply only when LED12 is lit in this view. Add 8 for LED11, 4 for LED10, 2 for LED9 and 1 for LED8. For example, LED10 and LED9 together mean `0x6`.

| LED11–8 | Meaning |
| --- | --- |
| `0x1` | Card did not become ready. |
| `0x2` | Timed out waiting for the command response (R1). |
| `0x3` | Card returned an R1 error. |
| `0x4` | Timed out waiting for snapshot data. |
| `0x5` | Timed out waiting for the card's data response. |
| `0x6` | Card rejected the block CRC. |
| `0x7` | Card rejected the write. |
| `0x8` | Unexpected card response. |
| `0x9` | Card stayed busy too long after writing. |
| `0xA` | Card reported a status error. |
| `0xE` | Card removal or reset interrupted the save. |
| `0xF` | The writer finished without consuming exactly 512 bytes. |

#### Boot scan (SW3 on)

Check the full byte first. The following codes override the individual LED meanings below.

| LED15–8 | Boot phase or special result |
| --- | --- |
| `0x40–0x4F` | Waiting for the SD interface and DDR2 receiver to become ready. |
| `0x50–0x5F` | ROM loader active. The low nibble identifies the loader state. |
| `0x60–0x6F` / `0x70–0x7F` | Reading bank A / B, including any payload re-read. |
| `0x81` | Save bypass active. Restore and writes are disabled for this session. |
| `0x82` | The selected payload failed its second read or CRC check. |
| `0x83` | Waiting for PRG RAM initialization to finish. |

After a normal scan, the display retains the boot result until the next boot. Saving during gameplay does not refresh it. In each pair, the higher LED represents bank A and the lower LED represents bank B.

| LED | Meaning when lit |
| --- | --- |
| 15 | Scan finished. |
| 14 | A read failed or the two save sequence numbers conflict. |
| 13 / 12 | Reads completed without an I/O error for A / B. An empty bank can pass this check. |
| 11 / 10 | The commit sector contains the `NS` save signature for A / B. |
| 9 / 8 | A / B passed verification for this ROM and slot. Both can be valid. |

For example, `0xB0` means both banks were readable but neither had the save signature. `0xBF` means both copies verified without a sequence conflict.

### Troubleshooting

| Symptom | Check |
| --- | --- |
| LED0 off | Turn on SW0 and release BTNC. |
| LED5 off | Check that the microSD card is seated. |
| LED5 on, LED7 off | Try slot 0 with the raw nestest image. LED6 indicates card enable, not a successful read. |
| LED7 on, LED1 off | Check CPU RESET. LED2–4 show CPU instruction, PPU register and NMI activity. Short pulses can be hard to see. |
| Preview works but Start has no effect | Exit preview, close other serial clients, verify the COM port and update both the bitstream and bridge. |
| Gray screen with side bars | Check LED7 and LED1, then retry nestest before investigating mapper compatibility. |

## Design notes

The [top level](src/nexys4ddr_fpga_nes_top.v) connects the RP2A03 CPU/APU, RP2C02 PPU, cartridge, video and input logic. The 50T port retargets the three Clocking Wizard IPs and DDR2 MIG.

- **Cartridge** — [cartridge.v](src/cartridge/cartridge.v) uses DDR2 for PRG ROM, 16 KiB of physical PRG RAM and 256 KiB of CHR storage. Eight independently enabled 32 KiB CHR banks share a read-data multiplexer.
- **Video** — The [video controller](src/ppu/video_output_controller.v) stores six-bit palette indices in dual-clock distributed RAM. This saves 122,880 bits over an eight-bit 256 × 240 buffer. Doubling each pixel and line produces a centered 512 × 480 picture within 640 × 480 VGA.
- **Input** — [input_devices.v](src/input/input_devices.v) checks UART packets and updates both NES controller ports together. The PS/2 pins are reserved.

### Compatibility and test coverage

The RTL implements mapper **0** (NROM), **1** (MMC1), **2** (UxROM), **3** (CNROM), **4** (MMC3) and **7** (AxROM). Check the mapper of the exact ROM revision, especially for translations. Experimental **Mapper 199** support targets the Waixing FS309 board with 7-bit PRG banks, 8 KiB CHR RAM with MMC3 page selection for the Waixing Sanguo Waizhuan revision and 12 KiB of CPU-visible RAM at `$5000-$7FFF`. It shares MMC3 mirroring and clocks the IRQ filter from raw PPU A12. Other mapper 199 revisions may need unbanked CHR RAM. RAM writes are enabled throughout that window. Manual saves include the full 12 KiB window. The first 8 KiB map to `$6000-$7FFF` and the next 4 KiB map to `$5000-$5FFF`.

For a verified FS309 image, use an iNES header declaring mapper 199. The loader does not automatically reclassify mapper 74 images. See [NESdev Mapper 199](https://www.nesdev.org/wiki/INES_Mapper_199).

Hardware checks covered the displayed nestest instruction groups and Super Mario Bros. with VGA, audio and UART input. The Python bridge passed a virtual SDL controller test. End-to-end physical gamepad testing remains open. Direct keyboard input through the board's USB host port remains unresolved.

### Original design diagrams

These upstream diagrams describe the original architecture. Refer to the linked RTL for the 50T memory layout and controller routing.

![NES system architecture](readme_image/Struct_NES.drawio.png)

[Cartridge](readme_image/Struct_cartridge.drawio.png) · [SD bootloader](readme_image/Struct_bootloader_SD_card.drawio.png) · [ROM layout](readme_image/ROMsImages.drawio.png)

## Credits and license

Original HDL and diagrams by [Deltsov Ignatiy](https://github.com/deltsovignatiy/nexys4ddr_fpga_nes). See the [MIT license](LICENSE). The bundled nestest ROM and [documentation](nestest/nestest.txt) are by Kevin Horton.
