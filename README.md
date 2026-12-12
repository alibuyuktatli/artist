# A Rather Tremendous Item SysTem
Artist is an inventory management system for CC: Tweaked (requires MC 1.16.x or later). One could think of it as a
budget AE network. It offers an easy way to store and extract items, but powered entirely through ComputerCraft.

https://user-images.githubusercontent.com/4346137/159051788-2664b57e-b184-4e1d-b759-99e5c010d539.mp4

## Features
 - Index an arbitrary number of inventories (chests, barrels, etc...), allowing for insertion and extraction from them.
 - Simple interface to view and request items.
 - Inventory operations run in parallel, allowing for near-instant scanning and transfer of items.
 - Furnace management support, able to automatically refuel furnaces and insert smelted items into the main system.
 - Queued crafting on a crafting turtle, including craftable dependencies.
 - Keep configured quantities of items in output inventories.
 - Automatically dispose of items when you've got too many.

## Install
 - Place down a turtle and some chests, and connect them all together with wired modems and networking cable.
 - Run `wget run https://raw.githubusercontent.com/alibuyuktatli/artist/HEAD/installer.lua` on your computer to install artist.
 - Run `/artist.lua` to start it. You may want to call this from your `startup.lua` file!

## Basic usage
 - Type to filter items. All text inputs use standard [readline] keybindings, so <kbd>Ctrl+u</kbd> can be used to clear
   the filter. Items are searchable using display name, item id and enchantments.
 - You can scroll through the list with <kbd>↑</kbd>/<kbd>↓</kbd>/<kbd>PgUp</kbd>/<kbd>PgDown</kbd>.
 - Hold <kbd>Tab</kbd> to see additional information about an item, such as its durability or enchantments.
 - You can close Artist (or any dialog within Artist) by typing <kbd>Ctrl+d</kbd>.
 - To extract an item, press <kbd>Enter</kbd>. This brings up the "Extract" dialog. Hit <kbd>Enter</kbd> again to
   extract 64 items, or specify a different amount. The input box supports arbitrary expressions (like `64 * 2 + 16`),
   which can be useful when working with larger numbers.
 - Right-click an item to open its actions. Enter an amount, then choose **Extract** or **Send**. Use **Change**
   to cycle between ordinary furnaces and configured smelting machines. A partial or failed transfer is reported.
 - To smelt an item, press <kbd>Ctrl+Shift+f</kbd>. Here you can specify the number of items to smelt (defaulting to 64
   again) and the number of furnaces to use (defaults to all of them). This requires furnaces to be attached on the
   wired network.
 - On a crafting turtle, empty the non-grid slots, place a recipe in the 3×3 turtle crafting grid, and press
   <kbd>Ctrl+x</kbd> to teach it. Teaching performs one craft. Select a craftable item and press <kbd>Ctrl+z</kbd>
   to queue the requested number of output items, or <kbd>Ctrl+n</kbd> to delete its recipe. Crafting requires the
   turtle inventory to be empty; its output is returned to storage. Dependencies are made automatically and
   missing materials are reported before crafting begins. Recipes and their output names are stored in
   `.artist.d/src/craft.json`; the saved name is shown even when the item is out of stock.
   Requests are kept in memory, not persisted across restarts. The recipe records exact item hashes, including NBT;
   alternate ingredients, multiple recipes per output and non-crafting-turtle machines are not supported.
 - To keep an item in stock, teach its recipe, right-click it, select **Stock**, and save a target quantity.
   The **Stock** tab (<kbd>Ctrl+4</kbd>) lists rules and lets you edit, enable, disable, or delete them.
   When storage falls below the target, an automatic job is added to the existing Craft queue. Jobs already queued
   for that item, including paused jobs, are allowed to finish before another automatic job is added. Automatic
   jobs are marked `[AUTO]`; cancelling one disables its rule. Disabling or deleting a rule cancels its automatic
   jobs, with an active job stopping after its current batch. Changing a target does not resize an existing job.
   Rules persist in `.artist.d/src/auto-stock.json`, while queued jobs remain in memory. Output and other excluded
   inventories are not counted. If materials are missing, the rule retries after a missing ingredient increases;
   other crafting errors require saving or re-enabling the rule to retry. Targets may be exceeded by recipe batch size
   or other jobs.
 - Use the **Storage** and **Craft** tabs (or <kbd>Ctrl+1</kbd>/<kbd>Ctrl+2</kbd>) to switch between storage and
   the crafting queue. In Craft, click a job or select it with the arrow keys. Use the on-screen controls or
   <kbd>Ctrl+k</kbd> to cancel it, <kbd>Ctrl+↑</kbd>/<kbd>Ctrl+↓</kbd> to reorder waiting jobs, and
   <kbd>Ctrl+o</kbd> to pause or resume the selected job. Individually paused jobs are skipped while other jobs run.
   <kbd>Ctrl+p</kbd> pauses or resumes the entire queue independently of individual jobs. Pausing or cancelling
   an active job takes effect after the current batch is returned to storage; already produced items remain there.
   Individually paused active jobs release the turtle, and are replanned when resumed using the remaining output amount
   and then-current stock. A globally paused active job keeps the turtle reserved. Resuming the queue does not resume
   an individually paused job.
 - The **Info** tab (<kbd>Ctrl+3</kbd>) shows storage totals, occupied and free slots, item types and the contents
   of each indexed inventory, including slot numbers and counts. Inventories awaiting their first scan are listed
   separately and excluded from totals.
   Scroll with the mouse wheel, arrow keys or <kbd>PgUp</kbd>/<kbd>PgDown</kbd>; use left/right to view long names.
   Slot occupancy is not an exact item-capacity percentage: partially filled stacks may still have room.
   Output and other excluded inventories are not part of these statistics.

## Recipe cloud

The optional, single-user web application stores and edits **craft recipes only**. Inventory contents, queued jobs,
stock rules and machine settings are not synchronized. Run it on your own server with Node.js 18 or newer:

1. Copy the `cloud` directory to the server. Generate a private random token, for example with
   `node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"`. Keep it secret.
2. With Node.js 20.12 or newer, copy `cloud/.env.example` to `cloud/.env` and set `ARTIST_CLOUD_TOKEN` to the
   generated token. The server loads this file automatically; existing environment variables take precedence.
   Keep `.env` private and never commit it. Alternatively, set `ARTIST_CLOUD_TOKEN` in the environment directly
   (also supported on Node.js 18 when no `.env` exists). Run `node cloud/server.js` from the directory containing
   `cloud`. The server listens on `127.0.0.1:8080`; set `PORT` to change the port and `ARTIST_CLOUD_DATA` to
   change the default `cloud/data/recipes.json` data file. Back up this file; it is not synchronized automatically.
3. For local use, the browser and game may connect to `http://127.0.0.1:8080` if they run on the server host.
   For remote access, configure a reverse proxy to forward requests to the loopback server. HTTP sends the token
   and recipes unencrypted, so use it only in a trusted environment. HTTPS with a trusted certificate is
   strongly recommended for remote connections. Protect access to the host, proxy and data file.
4. Open the cloud address in a browser and enter the token. Create or edit recipes, apply changes to the draft,
   then **Save to cloud**. JSON import replaces the draft; export downloads it. Reload discards unsaved changes
   only after confirmation. The token is retained in browser-tab memory, not browser storage.
   Search matches only output IDs and display names, not ingredients. Enable **Regex search** for case-insensitive patterns
   (for example `^minecraft:.*planks$`); invalid patterns are shown without selecting any matches.
   Use recipe checkboxes or **Select visible** for bulk selection. Selection persists across filters;
   **Clear selection** clears all selections. **Delete selected** asks for confirmation and removes the selected
   recipes from the draft, including hidden selections. **Save to cloud** publishes edits and deletions.
5. On the ComputerCraft computer, enable HTTP in CC: Tweaked and configure the generated `.artist.d/config.lua`
   `cloud` group with, for example, `url = "http://127.0.0.1:8080"` (no path) and `token = "your-private-token"`.
   `127.0.0.1` refers to the host running the Minecraft server, not necessarily the player's computer.
   Restart Artist after changing the configuration. The CC: Tweaked HTTP allowlist must permit the server address;
   loopback and private network addresses may need explicit permission. Keep the configuration file and token private.

In the **Cloud** tab (<kbd>Ctrl+5</kbd>), choose **Upload** to add local recipes and replace matching cloud recipes
(matched by output hash), leaving cloud-only recipes intact,
or **Download** to replace all local recipes with the cloud recipes. Review the counts and revision, then press
**Confirm**; **Cancel** makes no changes. Sync is manual. If either side changes after preview, the operation
is rejected and must be prepared again. Browser saves also reject stale cloud revisions; export any unsaved
draft before reloading. Downloads replace local recipes without retaining a backup. A temporary rollback file
is used only during replacement and removed after success; make your own copy before downloading if needed.
Web saves replace the library with the draft so that intentional deletions are applied.

The installer fetches its manifest from the published repository, so local changes must be published before they
are available through the installation command above. This application does not provide hosting or HTTPS itself.

## Configuration
Artist writes a (documented) config option to `.artist.d/config.lua`, which can be used to change some of Artist's
behaviour.

Some options you may want to adjust:

 - `turtle` → `auto_drop`: Auto-drop items from the turtle's inventory when requested from the interface.
 - `furnace` → `fuels`: A list of valid fuels for the furnace.
 - `smelting` → `machines`: Named smelting machines, each with dedicated input and output inventories. For example:

   ```lua
   machines = {
     ["Smelting Factory"] = {
       input = "minecraft:chest_1",
       output = "minecraft:chest_2",
     },
   },
   ```

   Attach both chests to the wired modem network. Use pipes or hoppers to move items from the input chest into the
   machine and machine output into the output chest; configure the machine's item sides and supply its energy.
   Artist sends items to the input chest and periodically returns the output chest's contents to storage. The two
   chests must be dedicated to one machine and not configured as storage, pickup, dropoff, or other output chests.
   A successful transfer only confirms arrival in the input chest, not that the machine accepted or processed it.
   Mekanism Smelting Factory peripherals are excluded from storage indexing; direct machine transfer is not used.
   `smelting` → `delay` sets the output polling interval.
 - `dropoff` → `chests`: A list of "dropoff" chests. Items inserted into them are automatically transferred into the
   main system.
 - `output` → `chests`: Map output peripheral names to item hashes and desired counts. Items not listed, and quantities
   above the target, are returned to storage. Deficits are filled from storage, not crafted automatically.
   `output` → `delay` sets the interval between checks in seconds. For example:

   ```lua
   chests = {
     ["minecraft:chest_1"] = {
       ["minecraft:cobblestone"] = 128,
       ["minecraft:stone"] = 64,
     },
   },
   ```
 - `trashcan` → `items`: Discard items when you've got too many of them. This requires another turtle on the network
   running the [extra/trashcan.lua](extra/trashcan.lua) script. This is a mapping of items to the max number to stock.

   **Example:**
    ```lua
    items = {
      ["minecraft:cobblestone"] = 20000,
      ["minecraft:cobbled_deepslate"] = 20000,
    }
    ```

## Extending
Artist is intended to be somewhat extensible, and you can register your own custom modules (be aware that the API is not
stable though!) See the `examples/display.lua` file for an example.

## History
Artist is a pretty old program at this point. It was [first written in 2016][forum post] and, to my knowledge, was the
first "inventory management" program for CC. While the code has changed a lot, the core ideas and interface haven't.

It should be noted that this is not the only item system out there, nor is it necessarily the best. There's a couple of
other item systems I'm aware of out there:

 - **[Turtlegistics]:** This was the first inventory system to become popular on [SwitchCraft]. I _believe_ it's the
   first to use the turtle's inventory as a drop-off and pickup point (Artist used separate chests beforehand).
 - **[Milo] (see also [this forum post][milo forum]):** Milo is probably the most powerful inventory system out there,
   with support for crafting and remote item transfer (using Plethora's introspection module).

[forum post]: http://www.computercraft.info/forums2/index.php?/topic/27321-mc-189-1122-plethora/page__view__findpost__p__262475 "Artist on the ComputerCraft forums"
[turtlegistics]: https://github.com/apemanzilla/turtlegistics "Tutlegistics on GitHub"
[milo]: https://github.com/kepler155c/opus-apps/tree/develop-1.8/milo
[milo forum]: http://www.computercraft.info/forums2/index.php?/topic/29761-milo-crafting-and-inventory-system/
[switchcraft]: https://switchcraft.pw "The SwitchCraft Minecraft server"
[readline]: https://en.wikipedia.org/wiki/GNU_Readline "GNU Readline - Wikipedia"
