import SwiftUI

/// Listen-Zelle im Dashboard mit Beleg-Thumbnail, Kategorie, Händler, Status-Badge und Resttagen.
struct WarrantyRowView: View {
    let item: WarrantyItem
    @Environment(\.appServices) private var services

    private var status: WarrantyStatus {
        item.status()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            thumbnailView

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.productName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Spacer(minLength: 4)

                    if let price = item.formattedPrice {
                        Text(price)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: item.category.symbolName)
                        .font(.caption)
                        .foregroundStyle(item.category.accentColor)

                    Text(subtitleText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    StatusBadgeView(status: status)

                    Text(item.remainingDaysLabel())
                        .font(.caption.weight(.medium))
                        .foregroundStyle(status == .expired ? .secondary : status.color)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var subtitleText: String {
        if item.merchantName.isEmpty {
            return item.category.localizedTitle
        }
        return "\(item.merchantName) · \(item.category.localizedTitle)"
    }

    private var accessibilitySummary: String {
        var parts = [item.productName]
        if !item.merchantName.isEmpty {
            parts.append(item.merchantName)
        }
        parts.append(status.localizedTitle)
        parts.append(item.remainingDaysLabel())
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let firstAttachment = item.sortedAttachments.first {
            ThumbnailImageView(attachment: firstAttachment, fileStorage: services.fileStorage) {
                fallbackCategoryBadge
            }
            .frame(width: 52, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .accessibilityHidden(true)
        } else {
            fallbackCategoryBadge
                .frame(width: 52, height: 64)
                .accessibilityHidden(true)
        }
    }

    private var fallbackCategoryBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(item.category.accentColor.opacity(0.14))
            Image(systemName: item.category.symbolName)
                .font(.title3)
                .foregroundStyle(item.category.accentColor)
        }
    }
}
