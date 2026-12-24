/**
 * model_registry.d - `ModelRegistry`: names of `VersionedModel` types, used by
 * composite widgets to declare the models they accept
 * (`ViewComponent.declaredModels`).
 */
module yguilib.model_registry;

import yguilib.model : VersionedModel;

/// Dense index of a registered model type; `0` is the null id. Identifies a
/// type, not a model instance. Not stable across runs: never persist ids,
/// persist names.
struct ModelId {
  uint index;

  /// True for the null id (not a registered model type).
  bool isNull() const nothrow @safe @nogc pure {
    return index == 0;
  }
}

/// The null id: matches no registered model type.
enum ModelId nullModelId = ModelId(0);

/**
 * One-to-one mapping between model types and names, owned by one `UiSystem`
 * (`UiSystem.getModels()`). Append-only: ids are never removed. Main-thread
 * only.
 */
final class ModelRegistry {
  this() {
    fEntries = [Entry.init];
  }

  /// Number of registered types (the null id is not counted).
  size_t length() const {
    return fEntries.length - 1;
  }

  /// Registers model type `T` under `name` (must not be empty) and returns
  /// its id. Registering the same pair again returns the existing id;
  /// asserts that neither the name nor the type is used in another pair.
  ModelId register(T : VersionedModel)(string name) {
    assert(name.length != 0, "model name must not be empty");
    const ModelId byName = find(name);
    const ModelId byType = idFromType!T();
    assert(
      byName == byType,
      "model name or type is already registered differently: " ~ name
    );
    if (!byName.isNull) {
      return byName;
    }
    const id = ModelId(cast(uint) fEntries.length);
    fEntries ~= Entry(name, typeid(T), &isInstanceOf!T);
    return id;
  }

  /// Returns the id of `name`, or the null id when it is not registered.
  ModelId find(string name) const {
    foreach (i, ref const e; fEntries[1 .. $]) {
      if (e.name == name) {
        return ModelId(cast(uint) i + 1);
      }
    }
    return nullModelId;
  }

  /// Returns the id of model type `T`, or the null id when it is not
  /// registered. Base classes of `T` are not considered.
  ModelId idFromType(T : VersionedModel)() const {
    foreach (i, ref const e; fEntries[1 .. $]) {
      if (e.type is typeid(T)) {
        return ModelId(cast(uint) i + 1);
      }
    }
    return nullModelId;
  }

  /// True if `id` was returned by this registry.
  bool isRegistered(ModelId id) const {
    return !id.isNull && id.index < fEntries.length;
  }

  /// Returns the registered name of `id`, or `"#<index>"` when unknown
  /// (including the null id).
  string name(ModelId id) const {
    import std.conv : to;

    return isRegistered(id)
      ? fEntries[id.index].name : "#" ~ id.index.to!string;
  }

  /// True if `model` is of the type registered as `id` or a subclass of it.
  /// `model` is allowed to be null (returns false).
  bool isInstance(const VersionedModel model, ModelId id) const {
    assert(isRegistered(id), "model id is not registered in this registry");
    return fEntries[id.index].accepts(model);
  }

private:
  struct Entry {
    string name;
    TypeInfo_Class type;
    bool function(const VersionedModel) accepts;
  }

  static bool isInstanceOf(T)(const VersionedModel model) {
    return cast(const T) model !is null;
  }

  Entry[] fEntries;
}

version (unittest) {
  class BaseTestModel : VersionedModel {
  }

  final class DerivedTestModel : BaseTestModel {
  }

  final class OtherTestModel : VersionedModel {
  }
}

unittest {
  auto reg = new ModelRegistry();
  assert(reg.length == 0);
  assert(!reg.isRegistered(nullModelId));
  assert(reg.name(nullModelId) == "#0");
  assert(reg.find("test.base").isNull);
  assert(reg.idFromType!BaseTestModel().isNull);

  const base = reg.register!BaseTestModel("test.base");
  const other = reg.register!OtherTestModel("test.other");
  assert(reg.length == 2 && base != other);
  assert(reg.isRegistered(base));
  assert(reg.name(base) == "test.base");
  assert(reg.find("test.other") == other);
  assert(reg.idFromType!BaseTestModel() == base);
  assert(reg.idFromType!DerivedTestModel().isNull);

  // The same pair keeps its id.
  assert(reg.register!BaseTestModel("test.base") == base);
  assert(reg.length == 2);

  // Subclasses are accepted; other types and null are not.
  assert(reg.isInstance(new BaseTestModel(), base));
  assert(reg.isInstance(new DerivedTestModel(), base));
  assert(!reg.isInstance(new OtherTestModel(), base));
  assert(!reg.isInstance(null, base));
}

// A name or a type cannot be used in two pairs.
unittest {
  import core.exception : AssertError;

  auto reg = new ModelRegistry();
  reg.register!BaseTestModel("test.base");
  bool nameThrew = false;
  try {
    reg.register!OtherTestModel("test.base");
  } catch (AssertError) {
    nameThrew = true;
  }
  assert(nameThrew);

  bool typeThrew = false;
  try {
    reg.register!BaseTestModel("test.alias");
  } catch (AssertError) {
    typeThrew = true;
  }
  assert(typeThrew);
}
