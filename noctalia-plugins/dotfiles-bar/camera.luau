--!nonstrict
-- Camera button: toggles the live camera wall (camera_panel.luau).
function update()
  barWidget.setGlyph("camera")
  barWidget.setTooltip("Cameras: live view, PTZ and audio")
end

function onClick()
  noctalia.togglePanel("john/dotfiles-bar:camera-panel")
end
