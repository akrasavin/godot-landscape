#include "register_types.h"

#include "landscape.h"
#include "landscape_brush.h"
#include "landscape_data.h"
#include "landscape_io.h"
#include "landscape_layer.h"
#include "landscape_material.h"
#include "landscape_mesh_data.h"
#include "landscape_ops.h"

#include <gdextension_interface.h>
#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_landscape_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(LandscapeData);
	GDREGISTER_CLASS(LandscapeLayer);
	GDREGISTER_CLASS(LandscapeMaterial);
	GDREGISTER_CLASS(Landscape);
	GDREGISTER_CLASS(LandscapeBrush);
	GDREGISTER_CLASS(LandscapeRegion);
	GDREGISTER_CLASS(LandscapeOps);
	GDREGISTER_CLASS(LandscapeIO);
	GDREGISTER_CLASS(LandscapeMeshData);
}

void uninitialize_landscape_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		LandscapeMaterial::clear_retro_shaders();
	}
}

extern "C" GDExtensionBool GDE_EXPORT landscape_library_init(GDExtensionInterfaceGetProcAddress p_get_proc_address, GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_landscape_module);
	init_obj.register_terminator(uninitialize_landscape_module);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
