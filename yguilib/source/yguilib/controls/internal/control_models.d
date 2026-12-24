module yguilib.controls.internal.control_models;

import yguilib.controls.checkbox_model : CheckboxModel;
import yguilib.model_registry : ModelRegistry;

package(yguilib):

/// Registers the model types declared by yguilib composite controls under
/// `"yguilib.<control>"`. Called once by `UiSystemImpl`'s constructor.
/// Main-thread only.
void registerControlModels(ModelRegistry registry) {
  assert(registry !is null, "registry must not be null");
  registry.register!CheckboxModel("yguilib.checkbox");
}

unittest {
  auto registry = new ModelRegistry();
  registerControlModels(registry);
  const id = registry.find("yguilib.checkbox");
  assert(!id.isNull && registry.idFromType!CheckboxModel() == id);
}
