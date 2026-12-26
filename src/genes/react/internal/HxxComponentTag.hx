package genes.react.internal;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Type;

/**
 * The value that one capitalized HXX tag names.
 */
typedef HxxComponentTagResolution = {
  /** The tag expression for the marker call. */
  final expr: Expr;

  /**
   * The Haxe type of the tag, or `null` when the tag was not typed here. The
   * caller then types `expr` itself, as it did before this class existed, so
   * a name that fails to type, unknown or not, still fails with Haxe's own
   * error at the tag.
   */
  final type: Null<Type>;
}

/**
 * Finds the component that a capitalized HXX tag names.
 *
 * Why: in TSX, a component is often a function exported from a file of the
 * same name. The Haxe form of that is a module-level function in a module of
 * the same name:
 *
 * ```haxe
 * // ui/Badge.hx
 * package ui;
 * function Badge(props: BadgeProps): Element ...
 *
 * // ui/Card.hx
 * package ui;
 * function Card(): Element return <Badge label="New" />;
 * ```
 *
 * Haxe finds the other types of package `ui` without an import, but not the
 * module-level fields of its other modules: the expression `Badge` in
 * `ui.Card` fails with `Unknown identifier : Badge` unless the module writes
 * `import ui.Badge;`. That line has no other purpose, so each component
 * module of a package had to import its neighbors.
 *
 * What: the rule in one sentence is that a tag means what the same name
 * means in a Haxe expression at that place, and only where Haxe finds
 * nothing does it mean the module field of the current package. A tag
 * `<Name>` whose name is one identifier therefore resolves in this order.
 *
 * 1. Haxe's own lookup, exactly as for the expression `Name`: local
 *    variables, fields, the module's own declarations, imports (also those
 *    of `import.hx`), and the types that Haxe finds without an import.
 *    Whatever this finds keeps its meaning, so a tag that compiled before
 *    this rule names the same component now.
 * 2. When Haxe finds nothing, that is, it reports
 *    `Unknown identifier : Name` at the tag, the public module-level field
 *    `Name` of the module `Name` in the current package. This is the field
 *    that `import pack.Name;` would bring into scope, and the generated
 *    output is the same as with that import.
 * 3. Otherwise Haxe's error stays, unchanged and at the tag: the unknown
 *    identifier, or any other error, such as a name that exists but cannot
 *    be used there (`isUnknownIdentifier`).
 *
 * Two error cases fail at the tag:
 *
 * - `GTS-HXX-TAG-006` (ambiguous module tag): step 1 finds a type that cannot
 *   be a component (no `@:genes.jsxComponentProps`), and the current package
 *   also has the module field of step 2. An example is a package module
 *   `List.hx` with a function `List`, while Haxe's lookup finds the standard
 *   `List` class. Haxe itself ranks the types of the current package above
 *   those of parent packages, wildcard imports and the top-level package, so
 *   the module field may well be meant; but Haxe chose the type. HXX does not
 *   guess: the author imports the module (`import pack.List;`), which step 1
 *   then finds, or renames one of the two. Such a tag failed before too, with
 *   `GTS-HXX-TAG-002` (not a component). A type that is a component keeps its
 *   meaning, so code that compiled before still compiles.
 * - `GTS-HXX-TAG-007` (string or enum-abstract tag): step 1 finds an
 *   `enum abstract` value over `String`, a constant `String`, or an imported
 *   static `String` field (for example `enum abstract ButtonVariant(String)
 *   { final Link = "link"; }` brought into scope by `import ui.Button;` or
 *   `import.hx`). Without this check, Haxe resolves `<Link>` to `"link"` and
 *   HXX silently turns a component tag into an HTML tag. Local `String`
 *   variables and current-module non-inline `String` fields (`final Tag =
 *   "h2"; <Tag />`) remain supported as dynamic intrinsic tags.
 *
 * Out of scope: lowercase dotted tags (`<ui.Badge>` is an intrinsic tag name,
 * as before), modules of parent packages and of wildcard imports
 * (`import ui.*;` does not import module-level fields in Haxe either),
 * editor completion of such names, and the top-level package, together with
 * any name for which a top-level module of that name exists (Haxe does not
 * report `Unknown identifier` there; see `isUnknownIdentifier`).
 *
 * How: step 1 types the authored name with `Context.typeExpr`. Only when
 * that reports an unknown identifier does step 2 run: for any other error
 * the caller types the tag again, so Haxe reports that error as it would
 * without this class. In step 2, `Context.getModule` checks that the module
 * exists and declares the public field, and the name is typed again inside
 * `Context.withImports` with that one module import, so Haxe's own import
 * rules build the field access. `Context.storeTypedExpr` hands that typed
 * access to the marker call, because typing the bare name again outside the
 * import would fail. A qualified path `pack.Name.Name` would not be safe: a
 * local variable named like the first segment of the package would shadow
 * it. This runs while Haxe types the module that holds the markup, so the
 * lookup by name records a real dependency (see `src/genes/AGENTS.md`).
 *
 * Cost: step 1 replaces the typing of the tag that
 * `JsxContext.propsContract` does otherwise; it receives the type. Step 2
 * and the ambiguity check load one module, and run only for a tag that
 * Haxe cannot resolve or resolves to a type that is not a component. A
 * compilation server types the markup again when that module changes.
 *
 * Editors: an editor request with the cursor on the tag marks the stored
 * expression as a whole (`HxxDisplay`), so hover and go-to-definition answer
 * for the module field. A completion request at the tag does not type the
 * tag, so an unfinished name still gets Haxe's ordinary completion.
 *
 * See also: the "Component tags from the same package" section of
 * `docs/typescript-target/REACT_HXX.md`.
 */
class HxxComponentTag {
  /**
   * Resolves the component tag `name`, written at `pos`.
   *
   * `typeTag` is `false` for an editor completion request with the cursor on
   * the tag: the name is then returned unresolved, as before.
   *
   * `cursorInTag` is `true` for an editor hover or definition request with the
   * cursor on the tag itself: `GTS-HXX-TAG-007` is deferred so the editor can
   * still inspect what the tag resolved to.
   */
  public static function resolve(name: String, pos: Position, typeTag: Bool,
      cursorInTag = false): HxxComponentTagResolution {
    final authored = Context.parseInlineString(name, pos);
    final singleIdentifier = isIdentifier(name);
    if (!typeTag || (cursorInTag && !singleIdentifier))
      return {expr: authored, type: null};

    var found: Null<TypedExpr> = null;
    try {
      found = Context.typeExpr(authored);
    } catch (error:haxe.macro.Expr.Error) {
      // Only Haxe's answer that nothing has this name starts step 2, and
      // step 2 only applies to a single identifier. For any other error the
      // caller types the tag again and Haxe reports it.
      if (!singleIdentifier || !isUnknownIdentifier(error, name, pos))
        return {expr: authored, type: null};
    }
    if (found != null) {
      if (!cursorInTag)
        rejectStringTag(name, found, pos, singleIdentifier);
      if (singleIdentifier) {
        final typePath = typeThatIsNotComponent(found);
        if (typePath != null) {
          final candidate = packageModuleField(name);
          if (candidate != null)
            Context.error('[GTS-HXX-TAG-006] Tag `<$name>` is ambiguous: '
              + 'here Haxe resolves `$name` to the type `$typePath`, '
              + 'which is not a component, while module `$candidate` of the '
              + 'current package declares the module-level field `$name`. '
              + 'Import that module (`import $candidate;`) to use the field, '
              + 'or rename one of them.',
              pos);
        }
      }
      return {expr: authored, type: found.t};
    }

    final candidate = packageModuleField(name);
    if (candidate == null)
      return {expr: authored, type: null};
    final field = Context.withImports([candidate], [],
      () -> Context.typeExpr(Context.parseInlineString(name, pos)));
    if (!cursorInTag)
      rejectStringTag(name, field, pos, true);
    return {expr: Context.storeTypedExpr(field), type: field.t};
  }

  /**
   * Rejects a capitalized HXX tag whose name resolves to an `enum abstract`
   * string value, a constant `String`, or an imported static `String` field.
   *
   * Why: importing a module that declares `enum abstract ButtonVariant(String)
   * { final Link = "link"; }` (directly or in `import.hx`) shadows a component
   * import `import ui.Link;`, causing `<Link>` to silently emit an HTML
   * `<link>` element (genes-562s.13).
   *
   * Local `String` variables and current-module non-inline `String` fields
   * (for example `final Tag = "h2"; <Tag />`) remain accepted as dynamic
   * intrinsic tags.
   */
  static function rejectStringTag(name: String, found: TypedExpr,
      pos: Position, singleIdentifier: Bool): Void {
    final unwrapped = unwrapTransparent(found);
    if (unwrapped.expr.match(TLocal(_)))
      return;

    final localModule = Context.getLocalModule();
    final aliasName = name + 'Component';
    final constValue = stringConstant(unwrapped);
    final staticAccess = staticFieldAccess(unwrapped);

    switch Context.follow(found.t) {
      case TAbstract(abstractRef, _):
        final abs = abstractRef.get();
        if (abs.meta.has(':enum')
          && !(constValue == null && hasComponentPropsMeta(abs.meta))
          && isStringType(Context.followWithAbstracts(found.t))) {
          final abstractPath = abstractRef.toString();
          final absModule = abs.module;
          final importedStatic = staticAccess != null
            && staticAccess.owner.module != localModule ? staticAccess : null;
          final importModule = importedStatic != null ? importedStatic.owner.module : absModule;
          final inSameModule = importModule == localModule;
          final valueDesc = constValue != null ? 'the string value `"$constValue"`' : 'a string value';
          final origin = if (importedStatic != null
            && importedStatic.owner.module != absModule) {
            final fieldDesc = describeStaticField(importedStatic);
            'imported $fieldDesc of enum abstract `$abstractPath`';
          } else if (inSameModule)
            'enum abstract `$abstractPath` in this module' else
            if (absModule != abstractPath)
              'enum abstract `$abstractPath` (module `$absModule`)' else
              'enum abstract `$abstractPath`';
          final remediation = if (!singleIdentifier)
            'Use a component expression instead of an enum abstract value.' else
            if (inSameModule)
              'Import the component under another name (for example `import pack.$name as $aliasName;`), or rename the enum value.' else
              'Import the component under another name (for example `import pack.$name as $aliasName;`), or import only the needed types instead of `import $importModule;` (including in `import.hx`).';
          Context.error('[GTS-HXX-TAG-007] Tag `<$name>` resolves to $valueDesc '
            + 'from $origin, not a component. Capitalized HXX tags name '
            + 'components. $remediation',
            pos);
        }
      default:
    }

    if (!isStringType(found.t))
      return;

    if (constValue != null) {
      final remediation = singleIdentifier ? 'Import the component under another name (for example `import pack.$name as $aliasName;`), or import only the needed types instead of the module declaring `$name` (including in `import.hx`).' : 'Use a component expression, or bind a local `String` variable for a dynamic intrinsic tag.';
      Context.error('[GTS-HXX-TAG-007] Tag `<$name>` resolves to the constant '
        + '`String` value `"$constValue"`, not a component. Capitalized HXX '
        + 'tags name components. $remediation',
        pos);
    }

    if (staticAccess != null && staticAccess.owner.module != localModule) {
      final ownerModule = staticAccess.owner.module;
      final ownerDesc = describeStaticField(staticAccess);
      final remediation = singleIdentifier ? 'Import the component under another name (for example `import pack.$name as $aliasName;`), or import only the needed types instead of `import $ownerModule;` (including in `import.hx`).' : 'Use a component expression, or bind a local `String` variable for a dynamic intrinsic tag.';
      Context.error('[GTS-HXX-TAG-007] Tag `<$name>` resolves to the '
        + 'imported `String` $ownerDesc, not a component. Capitalized HXX '
        + 'tags name components. $remediation',
        pos);
    }
  }

  static function staticFieldAccess(unwrapped: TypedExpr): Null<{
    final owner: ClassType;
    final classPath: String;
    final fieldName: String;
  }> {
    return switch unwrapped.expr {
      case TField(_, FStatic(classRef, fieldRef)):
        {
          owner: classRef.get(),
          classPath: classRef.toString(),
          fieldName: fieldRef.get().name
        };
      case TCall(callee, []):
        switch unwrapTransparent(callee).expr {
          case TField(_, FStatic(classRef, getterRef)):
            final getterName = getterRef.get().name;
            if (!StringTools.startsWith(getterName, 'get_'))
              return null;
            final propName = getterName.substr(4);
            final owner = classRef.get();
            for (field in owner.statics.get()) {
              if (field.name == propName && field.kind.match(FVar(AccCall, _)))
                return {
                  owner: owner,
                  classPath: classRef.toString(),
                  fieldName: propName
                };
            }
            null;
          default:
            null;
        }
      default:
        null;
    };
  }

  static function describeStaticField(access: {
    final owner: ClassType;
    final classPath: String;
    final fieldName: String;
  }): String {
    final ownerModule = access.owner.module;
    final classPath = access.classPath;
    final fieldName = access.fieldName;
    return if (access.owner.kind.match(KModuleFields(_)))
      'module-level field `$fieldName` from module `$ownerModule`' else
      if (classPath == ownerModule) 'static field `$classPath.$fieldName`' else
        'static field `$classPath.$fieldName` (module `$ownerModule`)';
  }

  static function unwrapTransparent(expr: TypedExpr): TypedExpr {
    var current = expr;
    while (current != null) {
      switch current.expr {
        case TParenthesis(inner) | TMeta(_, inner) | TCast(inner, null):
          current = inner;
        default:
          return current;
      }
    }
    return expr;
  }

  static function stringConstant(unwrapped: TypedExpr): Null<String> {
    return switch unwrapped.expr {
      case TConst(TString(value)): value;
      default: null;
    }
  }

  static function isStringType(type: Type): Bool {
    return switch Context.follow(type) {
      case TInst(_.get() => {pack: [], name: 'String'}, _): true;
      default: false;
    }
  }

  static function hasComponentPropsMeta(meta: MetaAccess): Bool {
    return meta.has(':genes.jsxComponentProps')
      || meta.has('genes.jsxComponentProps');
  }

  /**
   * Whether `error`, from typing the tag name `name` written at `pos`, is
   * Haxe's answer that nothing of that name exists there.
   *
   * Why: a name can exist and still fail to type. Examples are an instance
   * field used in a static function (`Cannot access Name in static
   * function`), a private field (`Cannot access private field Name`), a
   * macro function (`Macro functions must be called immediately`), or a type
   * parameter (`Only @:const type parameters on @:generic classes can be
   * used as value`). Step 2 must not replace such a name with the module
   * field of the package, because the author meant the name that Haxe found.
   * Only Haxe's own "not found" answer may start step 2.
   *
   * What: `true` only for the message `Unknown identifier : Name` at the
   * tag itself. Haxe 4.3.7 gives a macro no error kind, only
   * `haxe.macro.Expr.Error` with a message and a position; that message is
   * the text of Haxe's `Unknown_ident` error, which Haxe raises at the end of
   * its name lookup (locals, fields, imports, types, type parameters). The
   * position check keeps out the same text from other code that typing the
   * name can reach, such as the initializer of a field.
   *
   * Every other error is `false`, also Haxe's
   * `Module Name does not define type Name`. Haxe reports that one instead of
   * `Unknown identifier` when a top-level module `Name` exists that declares
   * no type `Name`. In the top-level package that module is the candidate of
   * step 2 itself, so step 2 never runs there. Haxe reports this error before
   * it checks for an instance field or a type parameter of that name, so it
   * does not prove that nothing has the name; such a tag still needs the
   * import.
   *
   * The rule fails closed: if a later Haxe changes this text, step 2 stops
   * and the tag gets Haxe's error, never another name. The positive
   * fixtures then fail (`yarn test:genes-ts:tsx`). The negative fixtures
   * (`tests/genes-ts/snapshot/react/negative/moduletag/KnobErrors.hx` and
   * `hxx_negative_module_tag_top_level` in `Negative.hx`) check each error
   * above at the tag (`yarn test:genes-ts:hxx-diagnostic-ranges`).
   */
  static function isUnknownIdentifier(error: haxe.macro.Expr.Error,
      name: String, pos: Position): Bool {
    if (error.message != 'Unknown identifier : $name')
      return false;
    final at = Context.getPosInfos(error.pos);
    final tag = Context.getPosInfos(pos);
    return at.file == tag.file && at.min == tag.min && at.max == tag.max;
  }

  /**
   * The path of the type that `typed` names when it is a type expression
   * that cannot be a component, or `null`.
   *
   * A type is a component only through `@:genes.jsxComponentProps` on a
   * class, whose type expression has the type of its statics
   * (`JsxTypeChecker.componentContract`).
   */
  static function typeThatIsNotComponent(typed: TypedExpr): Null<String> {
    final path = switch typed.expr {
      case TTypeExpr(TClassDecl(ref)): ref.toString();
      case TTypeExpr(TEnumDecl(ref)): ref.toString();
      case TTypeExpr(TTypeDecl(ref)): ref.toString();
      case TTypeExpr(TAbstract(ref)): ref.toString();
      default: return null;
    }
    final component = switch Context.follow(typed.t) {
      case TAnonymous(anonymous):
        switch anonymous.get().status {
          case AClassStatics(classRef): hasComponentProps(classRef.get());
          default: false;
        }
      default: false;
    }
    return component ? null : path;
  }

  static function hasComponentProps(classType: ClassType): Bool {
    return hasComponentPropsMeta(classType.meta);
  }

  /**
   * The module path `pack.name` when the current package has a module
   * `name` that declares the public module-level field `name`, or `null`.
   */
  static function packageModuleField(name: String): Null<String> {
    final pack = Context.getLocalModule().split('.');
    pack.pop();
    final modulePath = pack.concat([name]).join('.');
    final types = moduleTypesOrNull(modulePath);
    if (types == null)
      return null;
    for (type in types)
      switch type {
        case TInst(classRef, _):
          final owner = classRef.get();
          if (owner.kind.match(KModuleFields(_)))
            for (field in owner.statics.get())
              if (field.name == name && field.isPublic)
                return modulePath;
        default:
      }
    return null;
  }

  /** The types of module `path`, or `null` when there is no such module. */
  static function moduleTypesOrNull(path: String): Null<Array<Type>> {
    return try Context.getModule(path) catch (_:haxe.macro.Expr.Error) null;
  }

  static function isIdentifier(name: String): Bool {
    for (index in 0...name.length) {
      final code = name.charCodeAt(index);
      final letter = (code >= 'a'.code && code <= 'z'.code)
        || (code >= 'A'.code && code <= 'Z'.code) || code == '_'.code;
      if (!letter && (index == 0 || code < '0'.code || code > '9'.code))
        return false;
    }
    return name.length > 0;
  }
}
#end
