import { dashboardWidgets as allWidgets } from "./demo-data"
import { isWorkspaceWidgetEnabled } from "./features"
export const dashboardWidgets = allWidgets.filter((widget) => isWorkspaceWidgetEnabled(widget.id))
