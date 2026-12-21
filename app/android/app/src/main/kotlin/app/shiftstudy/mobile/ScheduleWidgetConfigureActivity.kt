package app.shiftstudy.mobile

import android.app.Activity
import android.app.AlertDialog
import android.appwidget.AppWidgetManager
import android.content.ComponentName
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
    private var hasSavedScheduleConfiguration = false
    private var selectedContent = CONTENT_ALL
    private var fixedContent: Int? = null
    private var selectedAppearance = APPEARANCE_SYSTEM
    private var selectedBackground = WidgetBackgroundPreset.THEME
    private var selectedBackgroundOpacity = DEFAULT_WIDGET_BACKGROUND_OPACITY
    private lateinit var palette: Palette
    private lateinit var previewContent: FrameLayout
    private lateinit var previewCard: LinearLayout
    private lateinit var styleChoices: List<View>
    private lateinit var contentChoices: List<View>
    private lateinit var appearanceChoices: List<View>
    private lateinit var backgroundChoices: List<View>
    private lateinit var opacityLabel: TextView
    private lateinit var opacitySlider: SeekBar

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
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
        hasSavedScheduleConfiguration = providerKey == "schedule" && hasSavedType
        fixedType = ScheduleWidgetProvider.fixedConfigurationType(
            providerInfo.provider.className,
            hasSavedType,
        )
        fixedContent = ScheduleWidgetProvider.fixedContent(providerInfo.provider.className)
        selectedType = fixedType ?: prefs.getInt(
            typeKey(widgetId), ScheduleWidgetProvider.defaultType(providerInfo.provider.className),
        ).coerceIn(TYPE_NEXT_EVENT..TYPE_LAST)
        selectedContent = fixedContent ?: prefs.getInt(contentKey(widgetId), CONTENT_ALL)
            .coerceIn(CONTENT_ALL..CONTENT_DEADLINES)
        selectedAppearance = prefs.getInt(appearanceKey(widgetId), APPEARANCE_SYSTEM).coerceIn(APPEARANCE_SYSTEM..APPEARANCE_TRANSPARENT)
        selectedBackground = prefs.getInt(backgroundKey(widgetId), WidgetBackgroundPreset.THEME)
            .coerceIn(WidgetBackgroundPreset.THEME..WidgetBackgroundPreset.LAST)
        selectedBackgroundOpacity = clampWidgetBackgroundOpacity(
            prefs.getInt(backgroundOpacityKey(widgetId), DEFAULT_WIDGET_BACKGROUND_OPACITY),
        )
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
            setPadding(dp(22), dp(20), dp(22), dp(20))
        }
        content.addView(buildHeader())
        val savedProfiles = WidgetConfigurationProfileStore.profilesForProvider(
            WidgetConfigurationProfileStore.load(this),
            providerKey,
        )
        if (savedProfiles.isNotEmpty()) {
            content.addView(sectionTitle("Saved setups"), topMargin(dp(18)))
            content.addView(
                action("Use a saved setup", primary = false).apply {
                    setOnClickListener { chooseSavedSetup(savedProfiles) }
                },
                topMargin(dp(8)),
            )
        }
        if (fixedType == null) {
            content.addView(sectionTitle("Widget layout"), topMargin(dp(24)))
            styleChoices = buildStyleChoices(
                widgetLayoutChoices(providerKey, selectedType),
            ).also { choices -> choices.forEach(content::addView) }
        } else {
            styleChoices = emptyList()
            content.addView(sectionTitle("Widget"), topMargin(dp(24)))
            val type = fixedType!!
            val title = widgetConfigurationTypeLabel(
                type,
                selectedContent,
                resources.getStringArray(R.array.schedule_widget_type_options)[type],
            )
            content.addView(
                label(title, 16f, palette.text, Typeface.BOLD),
                topMargin(dp(2)),
            )
            content.addView(
                label(widgetFixedFamilyLayoutMessage(selectedContent, selectedType), 13f, palette.secondary),
                topMargin(dp(4)),
            )
        }
        contentChoices = buildChipChoices(resources.getStringArray(R.array.schedule_widget_content_options)) { selectedContent = it }
        if (fixedContent == null) {
            content.addView(
                sectionTitle(getString(R.string.schedule_widget_content_label)),
                topMargin(dp(18)),
            )
            content.addView(chipRow(contentChoices), topMargin(dp(10)))
        } else {
            contentChoices.forEach { it.visibility = View.GONE }
            val contentId = fixedContent!!
            content.addView(
                label(
                    widgetFixedFamilyContentMessage(contentId),
                    13f,
                    palette.secondary,
                ),
                topMargin(dp(6)),
            )
        }
        content.addView(sectionTitle("Appearance"), topMargin(dp(20)))
        appearanceChoices = buildChipChoices(resources.getStringArray(R.array.schedule_widget_appearance_options)) { selectedAppearance = it }
        content.addView(chipRow(appearanceChoices), topMargin(dp(10)))
        content.addView(sectionTitle("Background color"), topMargin(dp(20)))
        backgroundChoices = buildChipChoices(resources.getStringArray(R.array.schedule_widget_background_options)) {
            selectedBackground = it
        }
        content.addView(chipRow(backgroundChoices), topMargin(dp(10)))
        content.addView(
            label("Choose a preset for solid styles. Glass and Transparent keep their own finish.", 12f, palette.secondary),
            topMargin(dp(6)),
        )
        opacityLabel = label("Background opacity · $selectedBackgroundOpacity%", 14f, palette.text, Typeface.BOLD)
        content.addView(opacityLabel, topMargin(dp(16)))
        opacitySlider = SeekBar(this).apply {
            max = WIDGET_BACKGROUND_MAX_OPACITY - WIDGET_BACKGROUND_MIN_OPACITY
            progress = selectedBackgroundOpacity - WIDGET_BACKGROUND_MIN_OPACITY
            contentDescription = "Background opacity"
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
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
        content.addView(opacitySlider, topMargin(dp(2)))
        content.addView(
            label("Each widget keeps its own choices. You can resize it on your home screen at any time.", 13f, palette.secondary),
            topMargin(dp(16)),
        )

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
        header.addView(label("StudyShift  ·  WIDGETS", 13f, palette.accent, Typeface.BOLD))
        header.addView(label("Make it yours", 27f, palette.text, Typeface.BOLD), topMargin(dp(8)))
        header.addView(
            label("Choose what your home-screen schedule shows.", 15f, palette.secondary),
            topMargin(dp(4)),
        )

        previewCard = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(12), dp(12), dp(12))
            background = rounded(palette.surfaceAlt, dp(20), palette.border)
        }
        previewCard.addView(
            label("LIVE PREVIEW", 11f, palette.secondary, Typeface.BOLD),
        )
        previewContent = FrameLayout(this).apply {
            contentDescription = "Preview of the selected home-screen widget"
        }
        previewCard.addView(
            previewContent,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(widgetConfigurationPreviewHeightDp(selectedType)))
                .apply { topMargin = dp(10) },
        )
        header.addView(previewCard, topMargin(dp(18)))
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

    private fun buildStyleChoices(types: List<Int>): List<View> {
        val labels = resources.getStringArray(R.array.schedule_widget_type_options)
        return types.map { type ->
            val value = widgetConfigurationTypeLabel(type, selectedContent, labels[type])
            val explanation = widgetConfigurationTypeExplanation(type)
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(14), dp(10), dp(14), dp(10))
                isClickable = true
                isFocusable = true
                minimumHeight = dp(60)
                setOnClickListener {
                    selectedType = type
                    updateSelectionStyles()
                    updatePreview()
                }
            }
            val texts = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            texts.addView(label(value, 15f, palette.text, Typeface.BOLD))
            texts.addView(label(explanation, 12f, palette.secondary), topMargin(dp(2)))
            row.addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            row.addView(selectionMark(type == selectedType))
            row.tag = "style:$type"
            row.contentDescription = "$value. $explanation"
            row.setOnClickListener {
                selectedType = type
                updateSelectionStyles()
                updatePreview()
            }
            row
        }
    }

    private fun buildChipChoices(labels: Array<String>, onSelect: (Int) -> Unit): List<View> =
        labels.mapIndexed { index, value ->
            val chip = TextView(this).apply {
                text = value
                textSize = 13f
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                gravity = Gravity.CENTER
                setPadding(dp(14), dp(9), dp(14), dp(9))
                minHeight = dp(48)
                isClickable = true
                isFocusable = true
                tag = "chip:$index"
                setOnClickListener {
                    onSelect(index)
                    updateSelectionStyles()
                    updatePreview()
                }
            }
            chip
        }

    private fun chipRow(chips: List<View>) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        chips.chunked(2).forEach { choices ->
            val row = LinearLayout(this@ScheduleWidgetConfigureActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            choices.forEachIndexed { index, chip ->
                row.addView(
                    chip,
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                        .apply { if (index > 0) leftMargin = dp(8) },
                )
            }
            if (choices.size == 1) {
                row.addView(View(this@ScheduleWidgetConfigureActivity), weightWrap())
            }
            addView(
                row,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply { if (childCount > 0) topMargin = dp(8) },
            )
        }
    }

    private fun weightWrap() =
        LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)

    private fun buildActions(): View {
        val actions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            setPadding(dp(18), dp(10), dp(18), dp(14))
            setBackgroundColor(palette.surface)
        }
        val cancel = action("Cancel", primary = false).apply { setOnClickListener { finish() } }
        val save = action("Save widget", primary = true).apply {
            setOnClickListener {
                getSharedPreferences(PREFERENCES, MODE_PRIVATE).edit()
                    .putInt(typeKey(widgetId), selectedType)
                    .putInt(contentKey(widgetId), selectedContent)
                    .putInt(appearanceKey(widgetId), selectedAppearance)
                    .putInt(backgroundKey(widgetId), selectedBackground)
                    .putInt(backgroundOpacityKey(widgetId), selectedBackgroundOpacity)
                    .apply()
                ScheduleWidgetProvider.updateOne(this@ScheduleWidgetConfigureActivity, widgetId)
                ScheduleWidgetRefreshScheduler.reschedule(this@ScheduleWidgetConfigureActivity)
                setResult(Activity.RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
                finish()
            }
        }
        actions.addView(cancel, LinearLayout.LayoutParams(0, dp(48), 1f).apply { rightMargin = dp(10) })
        actions.addView(save, LinearLayout.LayoutParams(0, dp(48), 1f))
        return actions
    }

    private fun action(text: String, primary: Boolean) = TextView(this).apply {
        this.text = text
        textSize = 15f
        gravity = Gravity.CENTER
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        setTextColor(if (primary) Color.WHITE else palette.accent)
        background = rounded(
            if (primary) palette.accent else palette.surfaceAlt,
            dp(16),
            if (primary) palette.accent else palette.border,
        )
        isClickable = true
        isFocusable = true
    }

    private fun updateSelectionStyles() {
        styleChoices.forEach { view ->
            val type = view.tag.toString().substringAfter(':').toInt()
            val selected = type == selectedType
            view.visibility = if (fixedType != null && !selected) View.GONE else View.VISIBLE
            view.isSelected = selected
            view.background = rounded(
                if (selected) palette.accentContainer else palette.surfaceAlt,
                dp(16),
                if (selected) palette.accent else palette.border,
            )
            val fallback = resources.getStringArray(R.array.schedule_widget_type_options)[type]
            val label = widgetConfigurationTypeLabel(type, selectedContent, fallback)
            val texts = (view as? ViewGroup)?.getChildAt(0) as? ViewGroup
            (texts?.getChildAt(0) as? TextView)?.text = label
            view.contentDescription = "$label" +
                if (selected) ", selected" else ""
            // The row is reusable, so keep its visible and accessible selection
            // indicator synchronized with the highlighted row and live preview.
            val mark = (view as? ViewGroup)?.getChildAt(1) as? TextView
            mark?.let { updateSelectionMark(it, selected) }
        }
        contentChoices.forEachIndexed { index, view ->
            styleChip(view as TextView, index == selectedContent)
            if (fixedContent != null) view.visibility = View.GONE
        }
        appearanceChoices.forEachIndexed { index, view -> styleChip(view as TextView, index == selectedAppearance) }
        backgroundChoices.forEachIndexed { index, view ->
            val chip = view as TextView
            val selected = index == selectedBackground
            styleChip(chip, selected)
            val state = widgetBackgroundChoiceState(chip.text.toString(), selectedAppearance, selected)
            chip.isEnabled = state.enabled
            chip.alpha = state.alpha
            chip.contentDescription = state.contentDescription
        }
        opacitySlider.isEnabled = selectedAppearance != APPEARANCE_TRANSPARENT
        opacityLabel.alpha = if (opacitySlider.isEnabled) 1f else .55f
    }

    private fun styleChip(view: TextView, selected: Boolean) {
        view.isSelected = selected
        view.setTextColor(if (selected) palette.onAccent else palette.text)
        view.background = rounded(
            if (selected) palette.accent else palette.surfaceAlt,
            dp(24),
            if (selected) palette.accent else palette.border,
        )
        view.contentDescription = "${view.text}" + if (selected) ", selected" else ""
    }

    private fun updatePreview() {
        val manager = AppWidgetManager.getInstance(this)
        val widgetInfo = manager.getAppWidgetInfo(widgetId) ?: return
        val options = manager.getAppWidgetOptions(widgetId)
        val maxPreviewWidthDp =
            resources.displayMetrics.widthPixels / resources.displayMetrics.density - 68f
        val bounds = if (providerKey == "schedule") {
            scheduleWidgetConfigurationPreviewBounds(
                hasSavedConfiguration = hasSavedScheduleConfiguration,
                recommendedBounds = widgetConfigurationPreviewBounds(
                    selectedType,
                    maxPreviewWidthDp,
                ),
                actualWidthDp = options.getInt(
                    AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH,
                    0,
                ).toFloat(),
                actualHeightDp = options.getInt(
                    AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT,
                    0,
                ).toFloat(),
                maxPreviewWidthDp = maxPreviewWidthDp,
            )
        } else {
            val allocated = scheduleWidgetPreviewBounds(
                actualWidthDp = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0).toFloat(),
                actualHeightDp = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0).toFloat(),
                fallbackWidthDp = widgetInfo.minWidth.toFloat(),
                fallbackHeightDp = widgetInfo.minHeight.toFloat(),
            )
            val scale = minOf(1f, maxPreviewWidthDp / allocated.widthDp)
            ScheduleWidgetPreviewBounds(
                widthDp = allocated.widthDp * scale,
                heightDp = allocated.heightDp * scale,
            )
        }
        previewContent.layoutParams = previewContent.layoutParams.apply {
            height = dp(bounds.heightDp.toInt().coerceAtLeast(1))
        }
        val draft = WidgetConfigurationPreview(
            type = selectedType,
            content = selectedContent,
            appearance = selectedAppearance,
            background = selectedBackground,
            opacity = selectedBackgroundOpacity,
        )
        val renderedPreview = ScheduleWidgetViews.renderConfigurationPreview(
            this,
            widgetId,
            bounds.widthDp,
            bounds.heightDp,
            draft,
        ).apply(this, previewContent)
        previewContent.removeAllViews()
        previewContent.addView(
            renderedPreview,
            FrameLayout.LayoutParams(
                dp(bounds.widthDp.toInt().coerceAtLeast(1)),
                dp(bounds.heightDp.toInt().coerceAtLeast(1)),
                Gravity.CENTER,
            ),
        )
        previewContent.contentDescription = "${widgetInfo.loadLabel(packageManager)} preview"
        previewContent.requestLayout()
    }

    private fun sectionTitle(text: String) = label(text, 17f, palette.text, Typeface.BOLD)

    private fun label(text: String, size: Float, color: Int, weight: Int = Typeface.NORMAL) =
        TextView(this).apply {
            this.text = text
            textSize = size
            setTextColor(color)
            typeface = Typeface.create("sans-serif", weight)
            setLineSpacing(dp(2).toFloat(), 1f)
        }

    private fun selectionMark(selected: Boolean) = TextView(this).apply {
        textSize = 16f
        gravity = Gravity.CENTER
        setTextColor(Color.WHITE)
        layoutParams = LinearLayout.LayoutParams(dp(26), dp(26))
        updateSelectionMark(this, selected)
    }

    private fun updateSelectionMark(mark: TextView, selected: Boolean) {
        mark.text = if (selected) "✓" else ""
        mark.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (selected) palette.accent else Color.TRANSPARENT)
            setStroke(dp(1), if (selected) palette.accent else palette.border)
        }
        mark.contentDescription = if (selected) "Selected" else "Not selected"
        mark.isSelected = selected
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
            onAccent = Color.WHITE,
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
        fun appearanceKey(widgetId: Int) = "appearance_$widgetId"
        fun backgroundKey(widgetId: Int) = "background_$widgetId"
        fun backgroundOpacityKey(widgetId: Int) = "background_opacity_$widgetId"
    }
}

private fun colorWithOpacity(color: Int, opacityPercent: Int): Int {
    val alpha = ((color ushr 24 and 0xFF) * opacityPercent.coerceIn(0, 100) / 100)
    return (color and 0x00FFFFFF) or (alpha shl 24)
}
