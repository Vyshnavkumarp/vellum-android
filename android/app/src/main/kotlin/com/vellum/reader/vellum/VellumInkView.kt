package com.vellum.reader.vellum

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import androidx.ink.authoring.InProgressStrokeId
import androidx.ink.authoring.InProgressStrokesFinishedListener
import androidx.ink.authoring.InProgressStrokesView
import androidx.ink.brush.Brush
import androidx.ink.brush.StockBrushes
import androidx.ink.strokes.Stroke
import androidx.input.motionprediction.MotionEventPredictor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class VellumInkPlatformViewFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val params = args as? Map<String, Any?> ?: emptyMap()
        return VellumInkView(context, messenger, viewId, params)
    }
}

@SuppressLint("ClickableViewAccessibility")
class VellumInkView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    params: Map<String, Any?>,
) : PlatformView, MethodChannel.MethodCallHandler, InProgressStrokesFinishedListener {

    private val container = FrameLayout(context)
    private val inProgressStrokesView = InProgressStrokesView(context)
    private val predictor = MotionEventPredictor.newInstance(container)
    private val channel = MethodChannel(messenger, "com.vellum.reader/ink_view_$viewId")

    private var currentColorArgb: Int = (params["colorArgb"] as? Number)?.toInt() ?: Color.BLACK
    private var currentSizeDp: Float = (params["strokeWidth"] as? Number)?.toFloat() ?: 3.0f
    private var currentBrushType: String = (params["brushType"] as? String) ?: "pen"
    private var palmRejectionEnabled: Boolean = (params["palmRejection"] as? Boolean) ?: true

    private var activeStrokeId: InProgressStrokeId? = null
    private var activePointerId: Int = MotionEvent.INVALID_POINTER_ID
    private val recordedPoints = mutableListOf<Map<String, Any>>()

    init {
        inProgressStrokesView.setBackgroundColor(Color.TRANSPARENT)
        inProgressStrokesView.addFinishedStrokesListener(this)
        container.setBackgroundColor(Color.TRANSPARENT)
        container.addView(
            inProgressStrokesView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )
        channel.setMethodCallHandler(this)

        container.setOnTouchListener { _, event ->
            handleTouch(event)
        }
    }

    private fun buildBrush(): Brush {
        val family = when (currentBrushType) {
            "highlighter" -> StockBrushes.highlighter()
            "marker" -> StockBrushes.marker()
            else -> StockBrushes.pressurePen()
        }
        return Brush.createWithColorIntArgb(
            family = family,
            colorIntArgb = currentColorArgb,
            size = currentSizeDp,
            epsilon = 0.1f,
        )
    }

    private fun shouldAcceptEvent(event: MotionEvent, pointerIndex: Int): Boolean {
        if (!palmRejectionEnabled) return true
        val toolType = event.getToolType(pointerIndex)
        return toolType == MotionEvent.TOOL_TYPE_STYLUS ||
            toolType == MotionEvent.TOOL_TYPE_ERASER ||
            toolType == MotionEvent.TOOL_TYPE_MOUSE
    }

    private fun recordNormalizedPoint(event: MotionEvent, pointerIndex: Int) {
        val w = container.width.coerceAtLeast(1).toFloat()
        val h = container.height.coerceAtLeast(1).toFloat()
        val x = (event.getX(pointerIndex) / w).coerceIn(0f, 1f).toDouble()
        val y = (event.getY(pointerIndex) / h).coerceIn(0f, 1f).toDouble()
        val pressure = event.getPressure(pointerIndex).coerceIn(0.05f, 1.0f).toDouble()
        recordedPoints.add(
            mapOf(
                "x" to x,
                "y" to y,
                "p" to pressure,
                "t" to event.eventTime,
            ),
        )
    }

    private fun handleTouch(event: MotionEvent): Boolean {
        predictor.record(event)
        val predicted = predictor.predict()
        try {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    val idx = event.actionIndex
                    if (!shouldAcceptEvent(event, idx)) return false
                    container.requestUnbufferedDispatch(event)
                    activePointerId = event.getPointerId(idx)
                    recordedPoints.clear()
                    recordNormalizedPoint(event, idx)
                    activeStrokeId = inProgressStrokesView.startStroke(
                        event = event,
                        pointerId = activePointerId,
                        brush = buildBrush(),
                    )
                    return true
                }

                MotionEvent.ACTION_MOVE -> {
                    val strokeId = activeStrokeId ?: return false
                    val idx = event.findPointerIndex(activePointerId)
                    if (idx == -1) return false
                    recordNormalizedPoint(event, idx)
                    inProgressStrokesView.addToStroke(
                        event = event,
                        pointerId = activePointerId,
                        strokeId = strokeId,
                        prediction = predicted,
                    )
                    return true
                }

                MotionEvent.ACTION_UP -> {
                    val strokeId = activeStrokeId ?: return false
                    val idx = event.findPointerIndex(activePointerId)
                    if (idx != -1) {
                        recordNormalizedPoint(event, idx)
                    }
                    inProgressStrokesView.finishStroke(
                        event = event,
                        pointerId = activePointerId,
                        strokeId = strokeId,
                    )
                    activeStrokeId = null
                    activePointerId = MotionEvent.INVALID_POINTER_ID
                    return true
                }

                MotionEvent.ACTION_CANCEL -> {
                    val strokeId = activeStrokeId ?: return false
                    inProgressStrokesView.cancelStroke(
                        strokeId = strokeId,
                        event = event,
                    )
                    activeStrokeId = null
                    activePointerId = MotionEvent.INVALID_POINTER_ID
                    recordedPoints.clear()
                    return true
                }
            }
        } finally {
            predicted?.recycle()
        }
        return false
    }

    override fun onStrokesFinished(strokes: Map<InProgressStrokeId, Stroke>) {
        if (strokes.isEmpty()) return
        val pointsCopy = recordedPoints.toList()
        for (strokeId in strokes.keys) {
            inProgressStrokesView.removeFinishedStrokes(setOf(strokeId))
        }
        if (pointsCopy.isNotEmpty()) {
            channel.invokeMethod(
                "onStrokeFinished",
                mapOf(
                    "colorArgb" to currentColorArgb,
                    "strokeWidth" to currentSizeDp.toDouble(),
                    "brushType" to currentBrushType,
                    "points" to pointsCopy,
                ),
            )
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "updateBrush" -> {
                currentColorArgb = (call.argument<Number>("colorArgb"))?.toInt() ?: currentColorArgb
                currentSizeDp = (call.argument<Number>("strokeWidth"))?.toFloat() ?: currentSizeDp
                currentBrushType = call.argument<String>("brushType") ?: currentBrushType
                palmRejectionEnabled = call.argument<Boolean>("palmRejection") ?: palmRejectionEnabled
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    override fun getView(): View = container

    override fun dispose() {
        inProgressStrokesView.removeFinishedStrokesListener(this)
        channel.setMethodCallHandler(null)
    }
}
