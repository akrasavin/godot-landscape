#include "landscape_region.h"
#include "landscape_data.h"

using namespace godot;

bool LandscapeRegion::is_valid() const {
	const int64_t count = int64_t(size.x) * size.y;
	return size.x > 0 && size.y > 0 && heights.size() == count && holes.size() == count && weights.size() == count * LandscapeData::MAX_LAYERS;
}

float LandscapeRegion::get_border_height() const {
	if (!is_valid()) {
		return 0.0f;
	}
	double sum = 0.0;
	int64_t count = 0;
	for (int z = 0; z < size.y; z++) {
		const bool edge = z == 0 || z == size.y - 1;
		for (int x = 0; x < size.x; x += (edge || size.x < 2) ? 1 : size.x - 1) {
			sum += heights[int64_t(z) * size.x + x];
			count++;
		}
	}
	return float(sum / count);
}

void LandscapeRegion::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_size", "size"), &LandscapeRegion::set_size);
	ClassDB::bind_method(D_METHOD("get_size"), &LandscapeRegion::get_size);
	ClassDB::bind_method(D_METHOD("set_heights", "heights"), &LandscapeRegion::set_heights);
	ClassDB::bind_method(D_METHOD("get_heights"), &LandscapeRegion::get_heights);
	ClassDB::bind_method(D_METHOD("set_weights", "weights"), &LandscapeRegion::set_weights);
	ClassDB::bind_method(D_METHOD("get_weights"), &LandscapeRegion::get_weights);
	ClassDB::bind_method(D_METHOD("set_holes", "holes"), &LandscapeRegion::set_holes);
	ClassDB::bind_method(D_METHOD("get_holes"), &LandscapeRegion::get_holes);
	ClassDB::bind_method(D_METHOD("is_valid"), &LandscapeRegion::is_valid);
	ClassDB::bind_method(D_METHOD("get_border_height"), &LandscapeRegion::get_border_height);
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR2I, "size"), "set_size", "get_size");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_FLOAT32_ARRAY, "heights"), "set_heights", "get_heights");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_BYTE_ARRAY, "weights"), "set_weights", "get_weights");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_BYTE_ARRAY, "holes"), "set_holes", "get_holes");
}
