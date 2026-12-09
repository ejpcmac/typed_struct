# SPDX-FileCopyrightText: 2018-2022, 2025 Jean-Philippe Cugnet <jean-philippe@cugnet.eu>
# SPDX-FileCopyrightText: 2018 Marcin Górnik <marcin.gornik@gmail.com>
# SPDX-FileCopyrightText: 2022 Jonathan Chukinas <chukinas@gmail.com>
# SPDX-FileCopyrightText: 2022 Balázs Jávorszky <javorszky.balazs@estyle.hu>
# SPDX-FileCopyrightText: 2022 Phil Chen <06fahchen@gmail.com>
# SPDX-FileCopyrightText: 2026 agustin2606 <agustinvarela2606@gmail.com>
#
# SPDX-License-Identifier: MIT

defmodule TypedStruct do
  @external_resource "README.md"
  @moduledoc "README.md"
             |> File.read!()
             |> String.split("<!-- @moduledoc -->")
             |> Enum.fetch!(1)

  @accumulating_attrs [
    :ts_plugins,
    :ts_plugin_fields,
    :ts_parameters,
    :ts_parameter_docs,
    :ts_fields,
    :ts_types,
    :ts_field_docs,
    :ts_enforce_keys
  ]

  @attrs_to_delete [:ts_enforce? | @accumulating_attrs]

  @doc false
  defmacro __using__(_) do
    quote do
      import TypedStruct, only: [typedstruct: 1, typedstruct: 2]
    end
  end

  @doc """
  Defines a typed struct.

  Inside a `typedstruct` block, each field is defined through the `field/2`
  macro.

  ## Options

    * `enforce` - if set to true, sets `enforce: true` to all fields by default.
      This can be overridden by setting `enforce: false` or a default value on
      individual fields.
    * `visibility` - the visibility of the type: `:public` (default),
      `:private` or `:opaque`.
    * `module` - if set, creates the struct in a submodule named `module`.
    * `opaque` - (deprecated, use `visibility: :opaque`) if set to true,
      creates an opaque type for the struct.

  ## Examples

      defmodule MyStruct do
        use TypedStruct

        typedstruct do
          field :field_one, String.t()
          field :field_two, integer(), enforce: true
          field :field_three, boolean(), enforce: true
          field :field_four, atom(), default: :hey
        end
      end

  The following is an equivalent using the *enforce by default* behaviour:

      defmodule MyStruct do
        use TypedStruct

        typedstruct enforce: true do
          field :field_one, String.t(), enforce: false
          field :field_two, integer()
          field :field_three, boolean()
          field :field_four, atom(), default: :hey
        end
      end

  You can also add type parameters:

      defmodule MyModule do
        use TypedStruct

        typedstruct do
          parameter :type

          field :field, type
        end
      end

  You can create the struct in a submodule instead:

      defmodule MyModule do
        use TypedStruct

        typedstruct module: Struct do
          field :field_one, String.t()
          field :field_two, integer(), enforce: true
          field :field_three, boolean(), enforce: true
          field :field_four, atom(), default: :hey
        end
      end
  """
  defmacro typedstruct(opts \\ [], do: block) do
    opts = Keyword.put(opts, :visibility, visibility(opts, __CALLER__))
    ast = TypedStruct.__typedstruct__(block, opts)

    case opts[:module] do
      nil ->
        quote do
          # Create a lexical scope.
          (fn -> unquote(ast) end).()
        end

      module ->
        quote do
          defmodule unquote(module) do
            unquote(ast)
          end
        end
    end
  end

  @doc false
  def __typedstruct__(block, opts) do
    quote do
      Enum.each(unquote(@accumulating_attrs), fn attr ->
        Module.register_attribute(__MODULE__, attr, accumulate: true)
      end)

      Module.put_attribute(__MODULE__, :ts_enforce?, unquote(!!opts[:enforce]))
      @before_compile {unquote(__MODULE__), :__plugin_callbacks__}

      import TypedStruct
      unquote(block)

      @enforce_keys @ts_enforce_keys
      defstruct @ts_fields

      TypedStruct.__typedoc__(
        @ts_parameter_docs,
        @ts_field_docs,
        unquote(opts[:visibility])
      )

      TypedStruct.__type__(
        Enum.reverse(@ts_parameters),
        @ts_types,
        unquote(opts[:visibility])
      )
    end
  end

  @doc false
  defmacro __typedoc__(parameter_docs, field_docs, visibility) do
    quote bind_quoted: [
            parameter_docs: parameter_docs,
            field_docs: field_docs,
            visibility: visibility
          ] do
      parameter_docs =
        parameter_docs
        |> Enum.reverse()
        |> Enum.filter(fn {_, doc} -> !is_nil(doc) end)
        |> Enum.map_join("\n", fn {name, doc} -> "- `#{name}` - #{doc}" end)
        |> TypedStruct.__add_heading__("Type parameters")

      field_docs =
        field_docs
        |> Enum.reverse()
        |> Enum.filter(fn {_, doc} -> !is_nil(doc) end)
        |> Enum.map_join("\n", fn {name, doc} -> "- `#{name}` - #{doc}" end)
        |> TypedStruct.__add_heading__("Fields")

      if parameter_docs != "" || field_docs != "" do
        # If there are field docs, we complete the `@typedoc` with field
        # documentation. However, if there is no `@typedoc` already, or if the
        # type is private and cannot be documented, let’s emit a warning
        # instead.
        cond do
          visibility == :private ->
            IO.warn(
              """
              adding parameter or field documentation has no effect on a private type

              hint: private types cannot be documented
              """,
              Macro.Env.stacktrace(__ENV__)
            )

          Module.has_attribute?(__MODULE__, :typedoc) ->
            @typedoc """
            #{@typedoc}#{parameter_docs}#{field_docs}
            """

          true ->
            IO.warn(
              """
              adding parameter or field documentation has no effect without a @typedoc

              hint: add a @typedoc on your `typedstruct` definition
              """,
              Macro.Env.stacktrace(__ENV__)
            )
        end
      end
    end
  end

  @doc false
  def __add_heading__("", _heading), do: ""
  def __add_heading__(doc, heading), do: "\n\n## #{heading}\n\n#{doc}"

  @doc false
  defmacro __type__(parameters, types, visibility) do
    case visibility do
      :public ->
        quote bind_quoted: [parameters: parameters, types: types] do
          @type t(unquote_splicing(parameters)) :: %__MODULE__{
                  unquote_splicing(types)
                }
        end

      :private ->
        quote bind_quoted: [parameters: parameters, types: types] do
          @typep t(unquote_splicing(parameters)) :: %__MODULE__{
                   unquote_splicing(types)
                 }
        end

      :opaque ->
        quote bind_quoted: [parameters: parameters, types: types] do
          @opaque t(unquote_splicing(parameters)) :: %__MODULE__{
                    unquote_splicing(types)
                  }
        end
    end
  end

  # Gets the visibility of the type from the `typedstruct` options.
  defp visibility(opts, env) do
    case {Keyword.fetch(opts, :visibility), Keyword.fetch(opts, :opaque)} do
      {{:ok, _}, {:ok, _}} ->
        raise ArgumentError,
              "the visibility and opaque options cannot be set at the same time"

      {{:ok, visibility}, :error}
      when visibility in [:public, :private, :opaque] ->
        visibility

      {{:ok, visibility}, :error} ->
        raise ArgumentError,
              "the visibility must be :public, :private or :opaque, " <>
                "got #{inspect(visibility)}"

      {:error, {:ok, opaque}} ->
        IO.warn(
          """
          the opaque option is deprecated

          hint: use `visibility: :opaque` instead
          """,
          Macro.Env.stacktrace(env)
        )

        if opaque, do: :opaque, else: :public

      {:error, :error} ->
        :public
    end
  end

  @doc """
  Registers a plugin for the currently defined struct.

  ## Example

      typedstruct do
        plugin MyPlugin

        field :a_field, String.t()
      end

  For more information on how to define your own plugins, please see
  `TypedStruct.Plugin`. To use a third-party plugin, please refer directly to
  its documentation.
  """
  defmacro plugin(plugin, opts \\ []) do
    quote do
      Module.put_attribute(
        __MODULE__,
        :ts_plugins,
        {unquote(plugin), unquote(opts)}
      )

      require unquote(plugin)
      unquote(plugin).init(unquote(opts))
    end
  end

  @doc """
  Defines a type parameter for the currently defined struct.

  ## Example

      typedstruct do
        # Defines a type parameter named `type_param`
        parameter :type_param

        # The type parameter can be used as a type in the `field` macro.
        field :a_field, type_param
      end
  """
  defmacro parameter(name, opts \\ []) do
    quote bind_quoted: [name: name, opts: opts] do
      TypedStruct.__parameter__(name, opts, __ENV__)
    end
  end

  @doc false
  def __parameter__(name, opts, %Macro.Env{module: mod}) when is_atom(name) do
    Module.put_attribute(mod, :ts_parameters, Macro.var(name, mod))
    Module.put_attribute(mod, :ts_parameter_docs, {name, opts[:doc]})
  end

  def __parameter__(name, _opts, _env) do
    raise ArgumentError,
          "the name of a type parameter must be an atom, got #{inspect(name)}"
  end

  @doc """
  Defines a field in a typed struct.

  ## Example

      # A field named :example of type String.t()
      field :example, String.t()

  ## Options

    * `default` - sets the default value for the field
    * `enforce` - if set to true, enforces the field and makes its type
      non-nullable
    * `doc` - description for the field to be added to the `@typedoc`
  """
  defmacro field(name, type, opts \\ []) do
    quote bind_quoted: [name: name, type: Macro.escape(type), opts: opts] do
      TypedStruct.__field__(name, type, opts, __ENV__)
    end
  end

  @doc false
  def __field__(name, type, opts, %Macro.Env{module: mod} = env) do
    if not is_atom(name) do
      raise ArgumentError, "a field name must be an atom, got #{inspect(name)}"
    end

    if not ast?(type) do
      raise ArgumentError, "a field must have a type, got #{inspect(type)}"
    end

    if mod |> Module.get_attribute(:ts_fields) |> Keyword.has_key?(name) do
      raise ArgumentError, "the field #{inspect(name)} is already set"
    end

    has_default? = Keyword.has_key?(opts, :default)
    enforce_by_default? = Module.get_attribute(mod, :ts_enforce?)

    enforce? =
      if is_nil(opts[:enforce]),
        do: enforce_by_default? && !has_default?,
        else: !!opts[:enforce]

    nullable? = !has_default? && !enforce?

    Module.put_attribute(mod, :ts_fields, {name, opts[:default]})
    Module.put_attribute(mod, :ts_plugin_fields, {name, type, opts, env})
    Module.put_attribute(mod, :ts_types, {name, type_for(type, nullable?)})
    Module.put_attribute(mod, :ts_field_docs, {name, opts[:doc]})
    if enforce?, do: Module.put_attribute(mod, :ts_enforce_keys, name)
  end

  # Checks whether some value looks like Elixir AST.
  defp ast?({name, meta, params})
       when (is_atom(name) or is_tuple(name)) and is_list(meta) and
              (is_list(params) or is_nil(params)),
       do: true

  defp ast?(_), do: false

  # Makes the type nullable if the key is not enforced.
  defp type_for(type, false), do: type
  defp type_for(type, _), do: quote(do: unquote(type) | nil)

  @doc false
  defmacro __plugin_callbacks__(%Macro.Env{module: module}) do
    plugins = Module.get_attribute(module, :ts_plugins)
    fields = Module.get_attribute(module, :ts_plugin_fields) |> Enum.reverse()

    Enum.each(unquote(@attrs_to_delete), &Module.delete_attribute(module, &1))

    fields_block =
      for {plugin, plugin_opts} <- plugins,
          {name, type, field_opts, env} <- fields do
        plugin.field(name, type, field_opts ++ plugin_opts, env)
      end

    after_definition_block =
      for {plugin, plugin_opts} <- plugins do
        plugin.after_definition(plugin_opts)
      end

    quote do
      unquote_splicing(fields_block)
      unquote_splicing(after_definition_block)
    end
  end
end
