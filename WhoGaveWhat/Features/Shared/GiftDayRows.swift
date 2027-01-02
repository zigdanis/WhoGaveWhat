import SwiftUI

/// The gifts of one day and occasion as rows of a plain `List`. Together the rows draw one card with the date
/// beside it; each is a row of its own, so the list's tap and swipe-to-delete work per gift.
struct GiftDayRows: View {
    enum DateCaption {
        case weekday
        case month
    }

    let day: GiftDay
    let caption: DateCaption
    /// Whose received gifts show their value in green.
    let viewpointID: String?
    let deletionSource: GiftDeletionSource
    let composition: AppComposition

    var body: some View {
        ForEach(day.gifts) { gift in
            let isFirst = gift.id == day.gifts.first?.id
            let isLast = gift.id == day.gifts.last?.id
            PushButton(value: gift) {
                HStack(alignment: .top, spacing: 6) {
                    GiftDate(date: day.date, caption: caption)
                        .opacity(isFirst && day.startsDate ? 1 : 0)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        if isFirst {
                            Text(verbatim: title)
                                .font(Font.app(13, .semibold)).foregroundStyle(Color.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14)
                                .padding(.top, 12)
                        }
                        GiftRow(gift: gift, isReceived: gift.direction(relativeTo: viewpointID) == .received, composition: composition)
                        if !isLast { RowDivider().padding(.leading, 62) }
                    }
                    .background(Color.surface, in: CardFragment(roundsTop: isFirst, roundsBottom: isLast))
                }
                .padding(.bottom, isLast ? 12 : 0)
                .contentShape(Rectangle())
            }
            .accessibilityValue(Text(day.date, format: .dateTime.day().month(.wide).year()))
            .plainListRow()
            .swipeToDelete(
                title: Text("Delete this gift?"), allowsFullSwipe: true,
                failureTitle: Text("Could not delete the gift")
            ) {
                composition.deleteGift(id: gift.id, source: deletionSource)
            }
        }
    }

    /// The occasion, with the name of the only person celebrated on a birthday.
    private var title: String {
        let occasion = composition.data.localizedOccasion(day.occasion)
        let recipients = Set(day.gifts.map(\.recipientID))
        guard day.occasion == "Birthday", recipients.count == 1, let recipient = recipients.first else { return occasion }
        return "\(occasion) · \(composition.data.entityName(recipient))"
    }
}

private struct GiftDate: View {
    let date: Date
    let caption: GiftDayRows.DateCaption

    var body: some View {
        VStack(spacing: 0) {
            Text(date, format: .dateTime.day())
                .font(Font.app(24, .semibold)).foregroundStyle(Color.textPrimary)
            Text(date, format: caption == .weekday ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated))
                .font(Font.app(12, .semibold)).foregroundStyle(Color.textSecondary)
                .textCase(.uppercase)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: 44)
        .padding(.top, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// A gift's icon, name, people and value. Everything wraps instead of truncating, and at accessibility text
/// sizes the value moves below the name.
private struct GiftRow: View {
    let gift: Gift
    let isReceived: Bool
    let composition: AppComposition
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isInferringIcon = composition.pendingGiftIcons.contains(gift.id)
        HStack(alignment: .top, spacing: 10) {
            GiftSquare(emoji: gift.emoji, tint: Color.fillTrack, size: 38, fontSize: 20)
                .overlay(alignment: .bottomTrailing) {
                    if isInferringIcon {
                        ProgressView().controlSize(.mini).padding(2)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: gift.emoji)
                .animation(.easeInOut(duration: 0.2), value: isInferringIcon)
            VStack(alignment: .leading, spacing: 4) {
                let layout =
                    dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                layout {
                    Text(gift.name)
                        .font(Font.app(16, .semibold)).foregroundStyle(Color.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(formattedCurrency(gift.value, code: gift.currency.code))
                        .font(Font.app(16, .semibold, rounded: true))
                        .foregroundStyle(isReceived ? Color.received : Color.textPrimary)
                        .fixedSize()
                }
                GiftPeople(gift: gift, data: composition.data)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Giver → recipient with small faces, on one line or, when the names are long, on two.
private struct GiftPeople: View {
    let gift: Gift
    let data: AppData

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                person(gift.giverID)
                arrow
                person(gift.recipientID)
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 4) {
                person(gift.giverID)
                HStack(spacing: 6) {
                    arrow
                    person(gift.recipientID)
                }
            }
        }
        .font(Font.app(13, .regular)).foregroundStyle(Color.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: data.giftSubtitle(gift)))
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.textSecondary)
    }

    private func person(_ id: String) -> some View {
        HStack(spacing: 5) {
            AvatarView(
                initials: data.entityName(id).initials, color: Color(personHex: data.entityColorHex(id)), size: .mini,
                imageData: data.entityImageData(id))
            Text(data.entityName(id))
        }
    }
}

/// One row's part of a card that spans several list rows.
struct CardFragment: Shape {
    let roundsTop: Bool
    let roundsBottom: Bool

    func path(in rect: CGRect) -> Path {
        let radius = DesignMetrics.radiusLarge
        return UnevenRoundedRectangle(
            topLeadingRadius: roundsTop ? radius : 0, bottomLeadingRadius: roundsBottom ? radius : 0,
            bottomTrailingRadius: roundsBottom ? radius : 0, topTrailingRadius: roundsTop ? radius : 0,
            style: .continuous
        ).path(in: rect)
    }
}

/// A month or year with its total, above its days.
struct GiftGroupHeader<Detail: View>: View {
    let title: String
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: title.prefix(1).localizedUppercase + title.dropFirst())
                .font(Font.app(20, .bold)).foregroundStyle(Color.textPrimary)
            Spacer(minLength: 8)
            detail
                .font(Font.app(15, .semibold, rounded: true)).foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .plainListRow()
    }
}

extension View {
    /// A row that draws its own background, aligned with the cards of the other tabs.
    func plainListRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// The look shared by the lists made of `plainListRow`s.
    func plainCardList() -> some View {
        listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .readableColumn()
            .scrollContentBackground(.hidden)
            .softBottomScrollEdge()
            .background(Color.appBackground)
    }
}
