//
//  LinkCreditCell.swift
//  PartyUI
//
//  Created by lunginspector on 3/3/26.
//

import SwiftUI

public struct LinkCreditCell<Icon: View>: View {
    var image: Icon
    var name: String
    var description: String
    var url: String
    @Environment(\.openURL) var openURL
    
    public init(name: String, description: String, url: String = "", @ViewBuilder image: () -> Icon) {
        self.image = image()
        self.name = name
        self.description = description
        self.url = url
    }
    
    public var body: some View {
        Button(action: {
            guard !url.isEmpty, let destination = URL(string: url) else { return }
            openURL(destination)
        }) {
            HStack(spacing: spacing.creditCell) {
                image
                VStack(alignment: .leading) {
                    Text(name)
                        .fontWeight(.semibold)
                    Text(description)
                        .multilineTextAlignment(.leading)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !url.isEmpty {
                    Spacer()
                    Image(systemName: "chevron.right")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tertiary)
                        .imageScale(.small)
                }
            }
        }
        .foregroundStyle(Color(.label))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(description)
    }
}

// icon for credits cell
public struct LinkCreditIcon: View {
    var url: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    init(url: String) {
        self.url = url
    }
    
    public var body: some View {
        // While the avatar loads, or if it never arrives, a quiet neutral disc of the same size and
        // edge holds its place instead of a spinner that can turn forever. The photo fades in over it.
        let avatar = AsyncImage(
            url: URL(string: url),
            transaction: Transaction(animation: reduceMotion ? nil : .easeOut(duration: 0.25))
        ) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
                    .background(Color(.systemGray6))
            } else {
                Color(.tertiarySystemFill)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())

        if #available(iOS 19.0, *) {
            avatar
                .glassEffect(.regular, in: Circle())
        } else {
            avatar
                .overlay {
                    Circle()
                        .stroke(Color.primary.opacity(0.2), lineWidth: 1)
                }
        }
    }
}
