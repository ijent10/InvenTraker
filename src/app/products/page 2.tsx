import { Pencil, Plus } from "lucide-react"

import { DataTable } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { ButtonLink, Panel, StatusPill } from "@/components/ui"
import { getProducts } from "@/lib/server-data"

export default async function ProductsPage() {
  const products = await getProducts()

  return (
    <>
      <PageHeader
        title="Products"
        description="A central catalog for product identity, categories, units, expiration behavior, and future AI enrichment."
        actions={
          <ButtonLink href="/products/new" icon={<Plus className="h-4 w-4" />}>
            Add product
          </ButtonLink>
        }
      />

      <Panel>
        <DataTable
          columns={["Product", "SKU", "Department", "Category", "Location", "Display", "Default unit", "Nutrition", "Expiration", "Last cost", ""]}
          rows={products.map((product) => [
            <span key={`${product.id}-name`} className="font-semibold text-[var(--app-text)]">{product.name}</span>,
            product.sku ?? "None",
            product.department,
            product.category,
            product.location,
            product.displayAssignment?.isOnDisplay ? (
              <StatusPill key={`${product.id}-display`} tone="blue">
                {product.displayAssignment.displayName}
              </StatusPill>
            ) : (
              "Not on display"
            ),
            product.defaultUnit,
            product.hasNutritionInfo ? <StatusPill key={`${product.id}-nutrition`} tone="green">Tracked</StatusPill> : "None",
            product.expires ? <StatusPill key={product.id} tone="amber">Tracks dates</StatusPill> : "None",
            product.lastCost,
            <ButtonLink
              key={`${product.id}-edit`}
              href={`/products/${product.id}`}
              variant="ghost"
              className="px-2"
              icon={<Pencil className="h-4 w-4" />}
            >
              Edit
            </ButtonLink>
          ])}
        />
      </Panel>
    </>
  )
}
