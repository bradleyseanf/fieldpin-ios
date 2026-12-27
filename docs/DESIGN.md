---
name: Fieldpin
description: Four Garmin tools for quick checks and their iPhone companion.
colors:
  trail-lime: "#BBF65E"
  persimmon: "#FF795C"
  alpine-blue: "#72D9FF"
  marigold: "#FFD16C"
  dial-black: "#030709"
  bone: "#F5F7F4"
  subtle: "#B9C3C8"
  well: "#1B2429"
  warning: "#FFA27B"
  paper: "#F6F7F0"
  paper-dark: "#0C1616"
  ink: "#0E211F"
  ink-dark: "#F9FAF1"
  quiet-ink: "#4F6460"
  quiet-ink-dark: "#B6C7C0"
  pine: "#1A5946"
  pine-dark: "#B8F26C"
  night: "#101C1C"
  trail: "#BCF662"
  photo: "#FF8665"
  map-tint: "#DFF1BF"
  camera-tint: "#FFDACB"
  home-tint: "#FCEABD"
typography:
  dial-small:
    fontFamily: Gabarito
    fontSize: "25px"
    lineHeight: "29px"
  dial-body:
    fontFamily: Gabarito
    fontSize: "33px"
    lineHeight: "39px"
  dial-title:
    fontFamily: Gabarito
    fontSize: "44px"
    lineHeight: "52px"
  dial-readout:
    fontFamily: Anybody
    fontSize: "112px"
    lineHeight: "130px"
  intro:
    fontFamily: Gabarito
    fontSize: "40pt"
    fontWeight: 700
    letterSpacing: "-1.15pt"
  page:
    fontFamily: Gabarito
    fontSize: "33pt"
    fontWeight: 700
    letterSpacing: "-0.8pt"
  destination:
    fontFamily: Gabarito
    fontSize: "32pt"
    fontWeight: 700
    letterSpacing: "-0.7pt"
  destination-long:
    fontFamily: Gabarito
    fontSize: "25pt"
    fontWeight: 700
    letterSpacing: "-0.7pt"
  action:
    fontFamily: Gabarito
    fontSize: "20pt"
    fontWeight: 700
rounded:
  field: "18pt"
  destination: "28pt"
  route: "32pt"
spacing:
  dashboard-gap: "13pt"
  action-stack: "14pt"
  dashboard-inset: "20pt"
  header-inset: "24pt"
  intro-inset: "26pt"
components:
  strong-action:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.paper}"
    typography: "{typography.action}"
    padding: "14pt 15pt"
  secondary-action:
    textColor: "{colors.pine}"
  server-address:
    rounded: "{rounded.field}"
    padding: "0pt 17pt"
  destination-maps:
    backgroundColor: "{colors.map-tint}"
    textColor: "{colors.night}"
    typography: "{typography.destination}"
    rounded: "{rounded.destination}"
  destination-camera:
    backgroundColor: "{colors.camera-tint}"
    textColor: "{colors.night}"
    typography: "{typography.destination}"
    rounded: "{rounded.destination}"
  destination-controls:
    backgroundColor: "{colors.home-tint}"
    textColor: "{colors.night}"
    typography: "{typography.destination-long}"
    rounded: "{rounded.destination}"
  tabs:
    textColor: "{colors.pine}"
  shutter:
    size: "78pt"
  shutter-recording:
    backgroundColor: "{colors.photo}"
    size: "34pt"
  dial-action:
    textColor: "{colors.dial-black}"
    typography: "{typography.dial-body}"
    height: "69px"
  dial-range:
    textColor: "{colors.alpine-blue}"
    typography: "{typography.dial-small}"
    width: "76px"
    height: "55px"
  lamp:
    backgroundColor: "{colors.marigold}"
    textColor: "{colors.dial-black}"
    size: "132px"
  lamp-off:
    backgroundColor: "{colors.well}"
    textColor: "{colors.bone}"
    size: "132px"
---

# Design System: Fieldpin

## Overview

**Creative North Star: "Trail junctions"**

A good trail sign tells you where you are and which way to go in a glance. Give the route, viewfinder, temperature or selected device the most room on the dial. Put the next action within reach and leave the rest to the edges or a swipe.

On iPhone, a folded map, camera body or house switch identifies the destination. Use the same object on its entry screen. Once data arrives, give that space to the map, the live frame or the controls.

**Key characteristics**

- One clear action for the current state.
- Rounded lettering, compact figures and signs drawn with cutouts.
- A full circular canvas on Garmin and native navigation on iPhone.

## Colors

Four accents identify the tools. Dark surfaces keep watch labels legible over changing content.

### Primary

Wayloom traces the path in trail lime. Stillcue uses persimmon for video and stop. Thermlet ties the unit to its trace in alpine blue. Roomtap uses marigold for power and brightness, with the selected lamp color on the switch when available.

### Secondary

On iPhone, use the lighter trail and photo colors for route lines and camera controls. Keep night lettering on all three pale dashboard tints in both appearances.

### Neutral

On the watch, set bone text on dial black. Use `subtle` for supporting text, `well` for inactive controls and `warning` for stale readings. On iPhone, paper, ink, quiet ink and pine adapt to appearance. Increased Contrast promotes quiet ink to the system label color. The phone tokens round the sRGB values in `Fieldpin/App/Design.swift` to eight bits per channel.

**The State Rule.** Pair color with a visible change in shape, wording or position. Recording turns the shutter into a stop square and shows elapsed time.

## Typography

Gabarito carries titles and actions. Anybody gives Thermlet readings and Stillcue countdowns room for large figures. Native iOS text styles handle body copy, lists and tab labels.

### Hierarchy

Use each Garmin device’s own font atlas. Small, Body, Title and Readout use 25, 33, 44 and 112 px on the 390 px dial and 29, 38, 51 and 130 px on the 454 px dial. Measure names before drawing. Fall back to Small and then truncate with an ellipsis if needed.

On iPhone, scale the bold Gabarito styles with Dynamic Type. Intro titles can wrap. Page titles stay on one line. Give long dashboard labels the smaller destination style and hide the illustration at accessibility sizes.

## Layout

Draw in a 390 px square centered at (195, 195). Scale coordinates by the actual width divided by 390, rounding to the nearest pixel. Use the wide middle of the dial for the main reading or control. Check the top and bottom labels on both round displays.

On iPhone, keep the dashboard column within 540 pt. Each destination is at least 132 pt tall, with a calculated minimum that grows to 190 pt on taller screens. Let content scroll. In entry panels, shrink the illustration as the type grows and preserve room for the action.

## Elevation & Depth

Keep the watch flat. Use dark backplates over maps and camera frames. On iOS 26 and later, use Liquid Glass tinted with 34% black for the camera controls. Earlier versions use ultra-thin material. Small shadows separate the shutter and color selector from changing backgrounds.

## Shapes

Round the ends and joins of route lines. Use circles for direct manipulation, capsules for commands and continuous corners for destinations and route previews. Keep the hit shape of each destination aligned with its visible edge.

## Components

**Entry and navigation.** Pair the object illustration with a short title, the consequence of acting and a verb-led button. Place a plain secondary action below it when needed. Keep Home, Maps, Camera, Controls and Watch in the native tab bar. Present focused decisions in sheets.

**Phone actions and fields.** StrongAction fills the column with a capsule at least 58 pt high. Pressing reduces opacity to 85% and scale to 97.6%. Reduce Motion keeps the scale fixed. Disabled actions use 42% opacity. Keep the server field at least 58 pt high and show errors below it. Disable sign-in during a request or while the address is empty.

**Watch actions.** Center the command capsule on the dial. Add 54 px to the measured label width and clamp the result to 152 through 254 px on the base grid. Name the recovery action when data is missing.

**Map and shutter.** Preserve the center of the map for position and track. Keep the map scale and menu together near the lower edge. Anchor capture below the viewfinder center. Show a busy state while a command is pending.

**Temperature and lights.** Place the reading above a time-based trace. Leave visible gaps when history is missing. Keep the selected range below it. Center the light switch under the device name and show a slider only when brightness is adjustable.

## Do's and Don'ts

### Do:

- **Do** check both dial sizes, both phone appearances and accessibility text sizes.
- **Do** show when a reading was taken and give a direct way to retry a failed request.

### Don't:

- **Don't** fill an empty state with sample routes, devices, images or readings.
- **Don't** add decorative dividers, generic illustrations or a tutorial before the first useful action.
