# HiDPI scaled modes for the Gigabyte M32UC

macOS lists scaled ("looks like") sizes per display model; for this monitor it offered only "looks like 1920x1080"
and native 3840x2160. `DisplayProductID-3209` adds "looks like" 2560x1440, 2240x1260, 2048x1152, 1920x1080 and
1600x900, each drawn at twice the size and scaled to the panel (TRIED #97). Other monitors: copy it with your own
`DisplayVendorID`/`DisplayProductID` (`ioreg -l | grep -E "DisplayVendorID|DisplayProductID"`, hex in the path).

```sh
sudo mkdir -p /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-1c54
sudo cp gpu/display/DisplayProductID-3209 /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-1c54/
# log out and in (or reboot), then System Settings -> Displays, or: gpu/tools/dispmode 2560 1440 120
```
