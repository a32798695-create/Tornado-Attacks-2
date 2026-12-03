shader_type spatial;
// Wind vibration / wobble for tall street props (signs, lamps, traffic lights, billboards).
// Uses the global wind + tornado uniforms; amplitude grows with (height / sway_height)^2.
#define SWAY
#include "res://art/shaders/inc/surface_core.gdshaderinc"
