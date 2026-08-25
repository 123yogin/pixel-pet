# Custom Pixel Pet Assets

You can customize your Pixel Pet graphics by dropping PNG images into this `Assets/` folder!

## File Naming Format

Name your PNG files as `<skin name>_<state>_<frame index>.png`:

- `Capybara_idle_0.png`
- `Violet Octopus_walkingRight_0.png`
- `Orange Calico Neko_playing_1.png`

If a file is present in `Assets/`, the app will automatically load your custom PNG sprite instead of the procedural generator.

## Skin Names

| Skin name | Species |
| --- | --- |
| `Orange Calico Neko` | cat |
| `Tuxedo Black Cat` | cat |
| `Shiba Inu Dog` | dog |
| `Capybara` | capybara |
| `Cocoa Capybara` | capybara |
| `Violet Octopus` | octopus |
| `Coral Octopus` | octopus |

## States

`idle`, `walkingLeft`, `walkingRight`, `sitting`, `sleeping`, `stretch`, `groom`,
`playing`, `eating`, `dragged`, `falling`, `landing`, `happy`

Frame indexes run `0`–`3`. Walking cycles through all four; the other states
alternate between `0` and `1`.

Note that the menu wording for a state depends on the species — `eating` is
"Crunch Some Kibble" for a cat and "Crack Open a Crab" for an octopus — but the
file name always uses the state name from the list above.
