# Why PC Cleanup? A free, safe alternative to CCleaner

**PC Cleanup** clears the hidden junk that slowly fills up your computer. It shows you what it will remove before it deletes anything, and it leaves your passwords, logins and personal files alone.

It is free and has no ads. You can use it without creating an account.

---

## What it does, in everyday words

- **Frees up hidden space.** Over time your computer collects throw-away files: temporary files, old caches, update leftovers and crash reports. PC Cleanup finds them and clears them.
- **Shows you first, then asks.** It always starts with a *preview*: a list and a chart of what it would clean and how much space you would get back. Nothing is deleted until you choose an option.
- **Keeps your important stuff safe.** It never touches your saved passwords, website logins, cookies, browser history, browser extensions (like ad blockers), banking apps, or your documents, photos and downloads.
- **Checks your computer's health (Linux).** On Linux it shows battery charge and wear, CPU temperature, memory (RAM) use and graphics card status, with simple OK / WARM / HOT labels and friendly tips. It can also free up memory without closing your apps.
- **Finds duplicate big files (Windows).** It lists large files you have twice so you can decide. It only reports them and never deletes them itself.

---

## Quick comparison

| | **PC Cleanup** | **CCleaner (Free)** | **BleachBit** | **Windows Storage Sense** |
|---|---|---|---|---|
| **Price, ads & upsells** | ✅ Free, no ads, no "upgrade" pop-ups | ⚠️ Free version, but asks you to upgrade to paid Pro | ✅ Free, no ads | ✅ Free, built into Windows |
| **Preview before deleting** | ✅ Always previews first | ✅ "Analyze" button | ✅ "Preview" button | ⚠️ Shows totals, not a detailed list |
| **Passwords & logins safe by default** | ✅ Never touches passwords, cookies or sessions | ⚠️ Clears some cookies by default, which can sign you out of sites | ✅ Nothing is selected until you tick it | ✅ Doesn't touch browser data |
| **Battery, temperature & memory check** | ✅ On Linux (built in) | ⚠️ "Health Check" is about cleaning and apps, not battery or temperature | ❌ No | ❌ No |
| **Works offline & open source** | ✅ Fully offline, every line readable | ❌ Closed source | ✅ Offline, open source | ⚠️ Offline, but closed source |
| **Platforms** | Windows (`.exe` or scripts) + Linux | Windows, macOS, Android | Windows + Linux | Windows only |

<sub>Comparison based on each product's free edition and default settings as publicly documented in December 2026. Features of other products can change, so check their websites for the latest.</sub>

**In short:** PC Cleanup does one job and does it carefully. It previews first and never asks you to pay. It won't sign you out of websites, and it shows you exactly what it does.

---

## How to get started (2 steps)

1. **Download it.** Go to the [latest release](https://github.com/Oliul-Taj/pc-cleanup/releases/latest).
   - **Windows:** download `cleanup.exe`.
   - **Linux:** download the source and run `linux/install.sh` (see the [README](../README.md#linux)).
2. **Run it.** Double-click `cleanup.exe` (Windows) or type `cleanup` (Linux). You'll see the preview first. Then pick an option or press **q** to quit without changing anything.

> **Windows shows a blue "Windows protected your PC" box the first time?** That's normal for free apps that haven't paid for a code-signing certificate. Click **More info → Run anyway**. You only need to do this once.

**Good to know:** the Windows "your files" clean also empties your Recycle Bin, so restore anything you still need first.

---

Free and open source (MIT license). Questions or ideas? [Open an issue](https://github.com/Oliul-Taj/pc-cleanup/issues).
