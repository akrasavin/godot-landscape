#pragma once
#include "landscape_data.h"

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>

namespace godot {

// Heightmap and layer map files. Problems come back as text for the user, because
// a file that cannot be read is an everyday event and not a programming error.
class LandscapeIO : public RefCounted {
	GDCLASS(LandscapeIO, RefCounted)

protected:
	static void _bind_methods();

public:
	// Returns "error" (empty when it worked), "image" (heights in metres, FORMAT_RF)
	// and "bits" per value. PNG and R16 map black to p_low and white to p_high; EXR
	// already holds metres.
	static Dictionary import_heights(const String &p_path, float p_low, float p_high);
	// Returns "error" and "range", the heights that black and white stand for.
	static Dictionary export_heights(const Ref<LandscapeData> &p_data, const String &p_path);
	// Both return an error text, empty when it worked.
	static String import_weights(const Ref<LandscapeData> &p_data, int p_layer, const String &p_path);
	static String export_weights(const Ref<LandscapeData> &p_data, int p_layer, const String &p_path);
};

} // namespace godot
