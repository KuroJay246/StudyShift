package app.shiftstudy.mobile

import android.app.Activity
import android.app.AlertDialog
import android.appwidget.AppWidgetManager
import android.widget.ArrayAdapter
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.LinearLayout
import android.widget.FrameLayout
import android.widget.SeekBar
import android.widget.ScrollView
import android.widget.TextView

/** StudyShift-owned configuration UI; the launcher still owns placement/resizing. */
class ScheduleWidgetConfigureActivity : Activity() {
    private var widgetId = AppWidgetManager.INVALID_APPWIDGET_ID
    private var providerKey = "schedule"
    private var selectedType = TYPE_NEXT_EVENT
    private var fixedType: Int? = null
    private var selectedContent = CONTENT_ALL
    private var selectedPrivacy = false
    private var fixedContent: Int? = null
    private var selectedAppearance = APPEARANCE_SYSTEM
    private var selectedBackground = WidgetBackgroundPreset.THEME
    private var selectedBackgroundOpacity = DEFAULT_WIDGET_BACKGROUND_OPACITY
    private lateinit var palette: Palette
    private lateinit var previewContent: FrameLayout
    private val refreshRows = mutableListOf<() -> Unit>()
    private lateinit var opacityLabel: TextView
    private lateinit var opacitySlider: SeekBar

    private var previousAppearance = APPEARANCE_SYSTEM

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (!::previewContent.isInitialized) return
        outState.putInt("draftWidgetId", widgetId)
        outState.putInt("draftType", selectedType)
        outState.putInt("draftContent", selectedContent)
        outState.putBoolean("draftPrivacy", selectedPrivacy)
        outState.putInt("previousAppearance", previousAppearance)
        outState.putInt("draftAppearance", selectedAppearance)
        outState.putInt("draftBackground", selectedBackground)
        outState.putInt("draftOpacity", selectedBackgroundOpacity)
    }

    override fun onRestart() {
        super.onRestart()
        // Settings may have changed while this preview was in the back stack.
        applyStoredScreenPrivacy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyStoredScreenPrivacy()
        setResult(Activity.RESULT_CANCELED)
        widgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        if (intent.action != AppWidgetManager.ACTION_APPWIDGET_CONFIGURE ||
            widgetId == AppWidgetManager.INVALID_APPWIDGET_ID
        ) {
            finish()
            return
        }

        val manager = AppWidgetManager.getInstance(this)
        val providerInfo = manager.getAppWidgetInfo(widgetId)
        if (providerInfo == null || widgetId !in manager.getAppWidgetIds(providerInfo.provider)) {
            finish()
            return
        }
        providerKey = WidgetConfigurationProfileStore.providerKey(
            providerInfo.provider.className,
        ) ?: "schedule"

        val prefs = getSharedPreferences(PREFERENCES, MODE_PRIVATE)
        val hasSavedType = prefs.contains(typeKey(widgetId))
        fixedType = ScheduleWidgetProvider.fixedConfigurationType(
            providerInfo.provider.className,
            hasSavedType,
        )
        fixedContent = ScheduleWidgetProvider.fixedContent(providerInfo.provider.className)
        selectedType = fixedType ?: prefs.getInt(
            typeKey(widgetId), ScheduleWidgetProvider.defaultType(providerInfo.provider.className),
        ).coerceIn(TYPE_NEXT_EVENT..TYPE_LAST)
        selectedContent = fixedContent ?: prefs.getInt(contentKey(widgetId), CONTENT_ALL)
            .coerceIn(CONTENT_ALL..CONTENT_PLANS)
        selectedPrivacy = prefs.getBoolean(privacyKey(widgetId), false)
        selectedAppearance = prefs.getInt(appearanceKey(widgetId), APPEARANCE_SYSTEM).coerceIn(APPEARANCE_SYSTEM..APPEARANCE_TRANSPARENT)
        selectedBackground = prefs.getInt(backgroundKey(widgetId), WidgetBackgroundPreset.THEME)
            .coerceIn(WidgetBackgroundPreset.THEME..WidgetBackgroundPreset.LAST)
        selectedBackgroundOpacity = clampWidgetBackgroundOpacity(
            prefs.getInt(backgroundOpacityKey(widgetId), DEFAULT_WIDGET_BACKGROUND_OPACITY),
        )
        if (savedInstanceState != null && savedInstanceState.getInt("draftWidgetId", -1) == widgetId) {
            selectedType = fixedType ?: savedInstanceState.getInt("draftType", selectedType)
            selectedContent = fixedContent ?: savedInstanceState.getInt("draftContent", selectedContent)
            selectedPrivacy = savedInstanceState.getBoolean("draftPrivacy", selectedPrivacy)
            previousAppearance = savedInstanceState.getInt("previousAppearance", APPEARANCE_SYSTEM)
            selectedAppearance = savedInstanceState.getInt("draftAppearance", selectedAppearance)
            selectedBackground = savedInstanceState.getInt("draftBackground", selectedBackground)
            selectedBackgroundOpacity = savedInstanceState.getInt("draftOpacity", selectedBackgroundOpacity)
        }
        palette = loadPalette()
        window.statusBarColor = palette.surface
        window.navigationBarColor = palette.surface
        window.decorView.systemUiVisibility = if (palette.dark) 0 else
            (View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(palette.surface)
            setOnApplyWindowInsetsListener { view, insets ->
                val left: Int
                val top: Int
                val right: Int
                val bottom: Int
                if (android.os.Build.VERSION.SDK_INT >= 30) {
                    val bars = insets.getInsets(WindowInsets.Type.systemBars())
                    left = bars.left
                    top = bars.top
                    right = bars.right
                    bottom = bars.bottom
                } else {
                    @Suppress("DEPRECATION")
                    run {
                        left = insets.systemWindowInsetLeft
                        top = insets.systemWindowInsetTop
                        right = insets.systemWindowInsetRight
                        bottom = insets.systemWindowInsetBottom
                    }
                }
                view.setPadding(left, top, right, bottom)
                insets
            }
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(10), dp(16), dp(10), dp(20))
        }
        val header = buildHeader()
        // Keep the preview in sight while changing appearance on tall phones.
        // Compact windows and large text need the entire form to scroll together.
        if (pinWidgetPreview(resources.configuration.screenHeightDp, resources.configuration.fontScale,
                launcherWidgetBounds(this, manager.getAppWidgetOptions(widgetId)).heightDp.toInt())) {
            header.setPadding(dp(10), dp(12), dp(10), dp(8))
            root.addView(header, topMargin(0))
            content.setPadding(dp(10), 0, dp(10), dp(12))
        } else {
            content.addView(header)
        }
        fun group() = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = rounded(blend(palette.surfaceAlt, palette.accent, if (palette.dark) .085f else .035f), dp(24))
            setPadding(dp(18), 0, dp(18), 0)
            content.addView(this, topMargin(dp(16)))
        }
        val schedule = group()
        val layouts = widgetLayoutChoices(providerKey, selectedType)
        val titles = resources.getStringArray(R.array.schedule_widget_type_options)
        if (fixedType == null) choiceRow(schedule, "Layout", layouts, { selectedType },
            { widgetConfigurationTypeLabel(it, selectedContent, titles[it]).substringBefore(" · 2").substringBefore(" · 4") },
            { selectedType = it }, enabled = { fixedType == null && layouts.isNotEmpty() })
        val filters = resources.getStringArray(R.array.schedule_widget_content_options)
        choiceRow(schedule, "Schedules to show", filters.indices.toList(),
            { selectedContent }, { filters[it] }, { selectedContent = it }, enabled = { fixedContent == null })
        val privacySwitch = android.widget.Switch(this).apply {
            text = "Hide schedule details"
            textSize = 17f
            setTextColor(palette.text)
            minimumHeight = dp(56)
            switchPadding = dp(12)
            isChecked = selectedPrivacy
            setOnCheckedChangeListener { _, checked ->
                if (checked != selectedPrivacy) {
                    selectedPrivacy = checked
                    updatePreview()
                }
            }
        }
        schedule.addView(privacySwitch, topMargin(0))
        refreshRows.add { privacySwitch.isChecked = selectedPrivacy }
        val backgroundGroup = group()
        val backgroundSwitch = android.widget.Switch(this).apply {
            text = "Background"
            textSize = 17f
            setTextColor(palette.text)
            typeface = Typeface.DEFAULT_BOLD
            minimumHeight = dp(56)
            switchPadding = dp(12)
            val tint = android.content.res.ColorStateList(
                arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()),
                intArrayOf(palette.accent, palette.secondary),
            )
            trackTintList = tint
            thumbTintList = android.content.res.ColorStateList.valueOf(Color.WHITE)
            setOnCheckedChangeListener { _, checked ->
                if (checked == (selectedAppearance != APPEARANCE_TRANSPARENT)) return@setOnCheckedChangeListener
                if (!checked) previousAppearance = selectedAppearance
                selectedAppearance = if (checked) previousAppearance else APPEARANCE_TRANSPARENT
                updateSelectionStyles()
                updatePreview()
            }
        }
        backgroundGroup.addView(backgroundSwitch, topMargin(0))
        val options = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, 0, 0, dp(8))
        }
        backgroundGroup.addView(options, topMargin(0))
        refreshRows.add {
            backgroundSwitch.isChecked = selectedAppearance != APPEARANCE_TRANSPARENT
            options.visibility = if (backgroundSwitch.isChecked) View.VISIBLE else View.GONE
        }
        val looks = resources.getStringArray(R.array.schedule_widget_appearance_options)
        choiceRow(options, "Appearance", looks.indices.filter { it != APPEARANCE_TRANSPARENT },
            { selectedAppearance }, { looks[it] }, { selectedAppearance = it })
        val colors = resources.getStringArray(R.array.schedule_widget_background_options)
        choiceRow(options, "Color", colors.indices.toList(), { selectedBackground },
            { colors[it] }, { selectedBackground = it }, swatches = true,
            enabled = { widgetBackgroundChoiceState("", selectedAppearance).enabled })
        opacityLabel = label("Background opacity · $selectedBackgroundOpacity%", 14f, palette.text, Typeface.BOLD)
        options.addView(opacityLabel, topMargin(dp(16)))
        opacitySlider = SeekBar(this).apply {
            max = WIDGET_BACKGROUND_MAX_OPACITY - WIDGET_BACKGROUND_MIN_OPACITY
            progress = selectedBackgroundOpacity - WIDGET_BACKGROUND_MIN_OPACITY
            minimumHeight = dp(48)
            contentDescription = "Background opacity"
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
                    if (!fromUser) return
                    selectedBackgroundOpacity = clampWidgetBackgroundOpacity(
                        progress + WIDGET_BACKGROUND_MIN_OPACITY,
                    )
                    opacityLabel.text = "Background opacity · $selectedBackgroundOpacity%"
                    opacitySlider.contentDescription = "Background opacity, $selectedBackgroundOpacity percent"
                    updatePreview()
                }

                override fun onStartTrackingTouch(seekBar: SeekBar?) = Unit
                override fun onStopTrackingTouch(seekBar: SeekBar?) = Unit
            })
        }
        options.addView(opacitySlider, topMargin(dp(2)))
        val profiles = WidgetConfigurationProfileStore.profilesForProvider(
            WidgetConfigurationProfileStore.load(this), providerKey,
        )
        if (profiles.isNotEmpty()) {
            content.addView(action("Use a saved setup").apply {
                setOnClickListener { chooseSavedSetup(profiles) }
            }, topMargin(dp(8)))
        }

        val scroll = ScrollView(this).apply {
            isFillViewport = true
            clipToPadding = false
            addView(content, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
        }
        root.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(buildActions(), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        setContentView(root)
        updateSelectionStyles()
        updatePreview()
    }

    private fun buildHeader(): View {
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        header.addView(label("Widget settings", 22f, palette.accent, Typeface.BOLD).apply {
            setPaddingRelative(dp(18), 0, dp(18), 0)
        })
        previewContent = FrameLayout(this).apply {
            contentDescription = "Preview of the selected home-screen widget"
        }
        previewContent.addOnLayoutChangeListener { _, left, _, right, _, oldLeft, _, oldRight, _ ->
            if (right - left != oldRight - oldLeft && right > left) {
                previewContent.post { if (!isDestroyed && !isFinishing) updatePreview() }
            }
        }
        header.addView(previewContent, topMargin(dp(26)))
        header.setPadding(0, 0, 0, dp(14))
        return header
    }

    private fun chooseSavedSetup(profiles: List<WidgetConfigurationProfile>) {
        var selected = -1
        val dialog = AlertDialog.Builder(this)
            .setTitle("Choose a saved setup")
            .setSingleChoiceItems(profiles.map { it.label() }.toTypedArray(), -1) { _, index ->
                selected = index
            }
            .setNegativeButton("Cancel", null)
            .setPositiveButton("Apply setup", null)
            .create()
        dialog.setOnShowListener {
            val apply = dialog.getButton(AlertDialog.BUTTON_POSITIVE)
            apply.isEnabled = false
            dialog.listView.setOnItemClickListener { _, _, index, _ ->
                selected = index
                apply.isEnabled = true
            }
            apply.setOnClickListener {
                profiles.getOrNull(selected)?.let { profile ->
                    val settings = WidgetConfigurationProfileStore.applyToNewWidget(
                        profile,
                        fixedType,
                        fixedContent,
                    )
                    selectedType = settings.type
                    selectedContent = settings.content
                    selectedPrivacy = settings.privacy
                    selectedAppearance = settings.appearance
                    selectedBackground = settings.background
                    selectedBackgroundOpacity = settings.opacity
                    updateSelectionStyles()
                    updatePreview()
                }
                dialog.dismiss()
            }
        }
        dialog.show()
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled = false
    }

    private fun choiceRow(
        parent: LinearLayout,
        title: String,
        options: List<Int>,
        value: () -> Int,
        description: (Int) -> String,
        select: (Int) -> Unit,
        swatches: Boolean = false,
        enabled: () -> Boolean = { true },
    ) {
        if (parent.childCount > 0) {
            parent.addView(View(this).apply { setBackgroundColor(palette.border) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))
        }
        val row = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(68)
            setPadding(0, dp(8), 0, dp(8))
            val ripple = android.util.TypedValue()
            if (theme.resolveAttribute(android.R.attr.selectableItemBackground, ripple, true)) {
                setBackgroundResource(ripple.resourceId)
            }
        }
        val texts = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val summary = label("", 14f, palette.accent)
        texts.addView(label(title, 17f, palette.text, Typeface.BOLD))
        texts.addView(summary)
        row.addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        val sample = View(this)
        if (swatches) row.addView(sample, LinearLayout.LayoutParams(dp(24), dp(24)))
        parent.addView(row, topMargin(0))
        refreshRows.add {
            val editable = enabled()
            val selected = value()
            val current = description(selected)
            summary.text = if (!editable && swatches) "Managed by appearance" else current
            summary.setTextColor(if (editable) palette.accent else palette.secondary)
            row.contentDescription = "$title, ${summary.text}"
            row.isClickable = editable
            row.isFocusable = editable
            if (swatches) {
                sample.visibility = if (editable) View.VISIBLE else View.GONE
                sample.background = swatch(selected)
            }
        }
        row.setOnClickListener {
            if (!enabled()) return@setOnClickListener
            val adapter = object : ArrayAdapter<String>(
                this@ScheduleWidgetConfigureActivity, android.R.layout.simple_list_item_single_choice, options.map(description),
            ) {
                override fun getView(position: Int, convertView: View?, parent: ViewGroup): View {
                    val item = super.getView(position, convertView, parent) as TextView
                    item.setSingleLine(false)
                    item.minimumHeight = dp(52)
                    item.layoutParams?.height = ViewGroup.LayoutParams.WRAP_CONTENT
                    if (swatches) {
                        item.compoundDrawablePadding = dp(12)
                        item.setCompoundDrawablesRelativeWithIntrinsicBounds(swatch(options[position]), null, null, null)
                    }
                    return item
                }
            }
            AlertDialog.Builder(this).setTitle(title)
                .setSingleChoiceItems(adapter, options.indexOf(value())) { dialog, index ->
                    select(options[index])
                    updateSelectionStyles()
                    updatePreview()
                    dialog.dismiss()
                }
                .setNegativeButton("Cancel", null)
                .show()
        }
    }

    private fun swatch(preset: Int) = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setSize(dp(24), dp(24))
        setColor(if (preset == WidgetBackgroundPreset.THEME) palette.accent else widgetBackgroundPresetColor(preset))
        setStroke(dp(1), palette.border)
    }

    private fun buildActions(): View {
        val actions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            background = rounded(palette.surfaceAlt, dp(32))
            setPadding(dp(6), dp(2), dp(6), dp(2))
        }
        val cancel = action("Cancel").apply { setOnClickListener { finish() } }
        val save = action("Save").apply {
            setOnClickListener {
                getSharedPreferences(PREFERENCES, MODE_PRIVATE).edit()
                    .putInt(typeKey(widgetId), selectedType)
                    .putInt(contentKey(widgetId), selectedContent)
                    .putBoolean(privacyKey(widgetId), selectedPrivacy)
                    .putInt(appearanceKey(widgetId), selectedAppearance)
                    .putInt(backgroundKey(widgetId), selectedBackground)
                    .putInt(backgroundOpacityKey(widgetId), selectedBackgroundOpacity)
                    .apply()
                ScheduleWidgetRefreshScheduler.refreshAndReschedule(
                    this@ScheduleWidgetConfigureActivity, intArrayOf(widgetId),
                )
                setResult(Activity.RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
                finish()
            }
        }
        actions.addView(cancel, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        actions.addView(View(this).apply { setBackgroundColor(palette.border) }, LinearLayout.LayoutParams(dp(1), dp(18)))
        actions.addView(save, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        return FrameLayout(this).apply {
            setPadding(dp(12), dp(6), dp(12), dp(6))
            addView(actions, FrameLayout.LayoutParams(
                minOf(dp(220), resources.displayMetrics.widthPixels - dp(24)),
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER,
            ))
        }
    }

    private fun action(text: String) = TextView(this).apply {
        this.text = text
        textSize = 15f
        gravity = Gravity.CENTER
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        minimumHeight = dp(48)
        setTextColor(palette.accent)
        setTypeface(Typeface.DEFAULT, Typeface.BOLD)
        isClickable = true
        isFocusable = true
    }

    private fun updateSelectionStyles() {
        refreshRows.forEach { it() }
        val visible = selectedAppearance != APPEARANCE_TRANSPARENT
        opacitySlider.visibility = if (visible) View.VISIBLE else View.GONE
        opacityLabel.visibility = opacitySlider.visibility
        opacitySlider.progress = selectedBackgroundOpacity - WIDGET_BACKGROUND_MIN_OPACITY
        opacityLabel.text = "Background opacity · $selectedBackgroundOpacity%"
        opacitySlider.contentDescription = "Background opacity, $selectedBackgroundOpacity percent"
    }

    private fun updatePreview() {
        val manager = AppWidgetManager.getInstance(this)
        val widgetInfo = manager.getAppWidgetInfo(widgetId) ?: return
        val options = manager.getAppWidgetOptions(widgetId)
        val maxPreviewWidthDp =
            previewContent.width.takeIf { it > 0 }?.let { it / resources.displayMetrics.density }
                ?: return
        val allocation = launcherWidgetBounds(this, options)
        val bounds = scheduleWidgetConfigurationPreviewBounds(
            recommendedBounds = widgetConfigurationPreviewBounds(selectedType),
            actualWidthDp = allocation.widthDp,
            actualHeightDp = allocation.heightDp,
            maxPreviewWidthDp = maxPreviewWidthDp,
            launcherScale = options.getFloat("hsResizeRatio", 1f),
        )
        previewContent.layoutParams = previewContent.layoutParams.apply {
            height = Math.round(bounds.heightDp * resources.displayMetrics.density).coerceAtLeast(1)
        }
        val draft = WidgetConfigurationPreview(
            type = selectedType,
            content = selectedContent,
            privacy = selectedPrivacy,
            appearance = selectedAppearance,
            background = selectedBackground,
            opacity = selectedBackgroundOpacity,
        )
        val renderedPreview = ScheduleWidgetViews.renderConfigurationPreview(
            this,
            widgetId,
            bounds.allocation.widthDp,
            bounds.allocation.heightDp,
            draft,
        ).apply(this, previewContent)
        renderedPreview.scaleX = bounds.scale
        renderedPreview.scaleY = bounds.scale
        previewContent.removeAllViews()
        previewContent.addView(
            renderedPreview,
            FrameLayout.LayoutParams(
                Math.round(bounds.allocation.widthDp * resources.displayMetrics.density).coerceAtLeast(1),
                Math.round(bounds.allocation.heightDp * resources.displayMetrics.density).coerceAtLeast(1),
                Gravity.CENTER,
            ),
        )
        previewContent.contentDescription = "${widgetInfo.loadLabel(packageManager)} preview"
        previewContent.requestLayout()
    }

    private fun label(text: String, size: Float, color: Int, weight: Int = Typeface.NORMAL) =
        TextView(this).apply {
            this.text = text
            textSize = size
            setTextColor(color)
            typeface = Typeface.create("sans-serif", weight)
            setLineSpacing(dp(2).toFloat(), 1f)
        }

    private fun loadPalette(): Palette {
        val appearance = getSharedPreferences("startup_appearance", MODE_PRIVATE)
        val explicitTheme = appearance.getString("theme", null)
        val systemDark = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
        val dark = when (explicitTheme) {
            "dark" -> true
            "light" -> false
            else -> systemDark
        }
        val accentTheme = appearance.getString("accentTheme", "studyShiftBlue")
        val colors = when (accentTheme) {
            "teal" -> intArrayOf(0xFF063B37.toInt(), 0xFF00796B.toInt(), 0xFF30D6C2.toInt())
            "violet" -> intArrayOf(0xFF251052.toInt(), 0xFF6D28D9.toInt(), 0xFFB69CFF.toInt())
            "amber" -> intArrayOf(0xFF472900.toInt(), 0xFF9A5B00.toInt(), 0xFFFFC45C.toInt())
            "red" -> intArrayOf(0xFF54121D.toInt(), 0xFFE11D2E.toInt(), 0xFFFF5364.toInt())
            else -> intArrayOf(0xFF0B1F5B.toInt(), 0xFF0D47E1.toInt(), 0xFF1FB6FF.toInt())
        }
        return if (dark) Palette(
            dark = true,
            surface = Color.BLACK,
            surfaceAlt = 0xFF151515.toInt(),
            border = 0xFF353535.toInt(),
            text = 0xFFF5F5F5.toInt(),
            secondary = 0xFFB3B3B3.toInt(),
            accentContainer = blend(0xFF151A24.toInt(), colors[2], .20f),
            onAccent = Color.BLACK,
            accent = colors[2],
            featuredStart = colors[0],
            featuredEnd = colors[1],
        ) else Palette(
            dark = false,
            surface = 0xFFF7F9FE.toInt(),
            surfaceAlt = Color.WHITE,
            border = 0xFFDCE5F3.toInt(),
            text = 0xFF0F172A.toInt(),
            secondary = 0xFF475569.toInt(),
            accentContainer = blend(Color.WHITE, colors[1], .09f),
            onAccent = Color.WHITE,
            accent = colors[1],
            featuredStart = colors[0],
            featuredEnd = colors[1],
        )
    }

    private fun rounded(color: Int, radius: Int, stroke: Int? = null) = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        setColor(color)
        cornerRadius = radius.toFloat()
        stroke?.let { setStroke(dp(1), it) }
    }

    private fun roundedGradient(start: Int, end: Int, radius: Int) = GradientDrawable(
        GradientDrawable.Orientation.TL_BR,
        intArrayOf(start, end),
    ).apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = radius.toFloat()
    }

    private fun blend(base: Int, tint: Int, amount: Float): Int {
        fun channel(shift: Int): Int {
            val a = base ushr shift and 0xFF
            val b = tint ushr shift and 0xFF
            return (a + (b - a) * amount).toInt().coerceIn(0, 255)
        }
        return (channel(24) shl 24) or (channel(16) shl 16) or
            (channel(8) shl 8) or channel(0)
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
    private fun wrap() = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    private fun topMargin(value: Int) = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = value }

    private data class Palette(
        val dark: Boolean,
        val surface: Int,
        val surfaceAlt: Int,
        val border: Int,
        val text: Int,
        val secondary: Int,
        val accentContainer: Int,
        val onAccent: Int,
        val accent: Int,
        val featuredStart: Int,
        val featuredEnd: Int,
    )

    companion object {
        const val PREFERENCES = "shift_study_widget_instances"
        const val CONTENT_ALL = 0
        const val CONTENT_WORK = 1
        const val CONTENT_STUDY = 2
        const val CONTENT_CLASSES = 3
        const val CONTENT_DEADLINES = 4
        const val CONTENT_PLANS = 5
        const val APPEARANCE_SYSTEM = 0
        const val APPEARANCE_LIGHT = 1
        const val APPEARANCE_DARK = 2
        const val APPEARANCE_GLASS = 3
        const val APPEARANCE_TRANSPARENT = 4
        const val DEFAULT_WIDGET_BACKGROUND_OPACITY = 100
        const val TYPE_NEXT_EVENT = 0
        const val TYPE_TODAY = 1
        const val TYPE_WEEK = 2
        const val TYPE_MONTH = 3
        const val TYPE_WORK_SUMMARY = 4
        // Appended so saved configuration values for existing widgets remain stable.
        const val TYPE_EXPANDED_TODAY = 5
        const val TYPE_LAST = TYPE_EXPANDED_TODAY

        fun typeKey(widgetId: Int) = "type_$widgetId"
        fun contentKey(widgetId: Int) = "content_$widgetId"
        fun privacyKey(widgetId: Int) = "privacy_$widgetId"
        fun appearanceKey(widgetId: Int) = "appearance_$widgetId"
        fun backgroundKey(widgetId: Int) = "background_$widgetId"
        fun backgroundOpacityKey(widgetId: Int) = "background_opacity_$widgetId"
    }
}

private fun colorWithOpacity(color: Int, opacityPercent: Int): Int {
    val alpha = ((color ushr 24 and 0xFF) * opacityPercent.coerceIn(0, 100) / 100)
    return (color and 0x00FFFFFF) or (alpha shl 24)
}
